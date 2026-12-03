import AppKit
import ApplicationServices

enum DisplayModes {
  struct Description: Codable, Hashable {
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double

    init(_ mode: CGDisplayMode) {
      width = mode.width
      height = mode.height
      pixelWidth = mode.pixelWidth
      pixelHeight = mode.pixelHeight
      refreshRate = mode.refreshRate.isFinite ? mode.refreshRate : 0
    }

    var isHiDPI: Bool { pixelWidth > width && pixelHeight > height }

    var title: String {
      let rate = refreshRate > 0 ? String(format: "%.2f", refreshRate) + " Hz" : "System refresh rate"
      return "\(width) × \(height) · \(rate)"
    }
  }

  static func isSame(_ first: CGDisplayMode, _ second: CGDisplayMode) -> Bool {
    first.ioDisplayModeID == second.ioDisplayModeID && Description(first) == Description(second)
  }

  static func available(for display: CGDirectDisplayID) -> [CGDisplayMode] {
    let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
    let current = CGDisplayCopyDisplayMode(display)
    let modes = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
    var unique: [Description: CGDisplayMode] = [:]
    // Prefer macOS's current mode when more than one mode has the same visible parameters.
    for mode in modes where mode.isUsableForDesktopGUI() {
      let description = Description(mode)
      if unique[description] == nil { unique[description] = mode }
    }
    if let current = current { unique[Description(current)] = current }
    return unique.values.sorted {
      let first = Description($0)
      let second = Description($1)
      return (first.width, first.height, first.refreshRate, first.pixelWidth, first.pixelHeight)
        > (second.width, second.height, second.refreshRate, second.pixelWidth, second.pixelHeight)
    }
  }

  static func activeDisplayIDs() -> [CGDirectDisplayID]? {
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return nil }
    return Array(ids.prefix(Int(count)))
  }

  static func identity(for display: CGDirectDisplayID) -> UUID? {
    guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return nil }
    return UUID(uuidString: CFUUIDCreateString(nil, uuid) as String)
  }

  struct Origin: Codable, Equatable {
    let x: Int32
    let y: Int32

    init?(_ point: CGPoint) {
      guard let x = Int32(exactly: point.x), let y = Int32(exactly: point.y) else { return nil }
      self.x = x
      self.y = y
    }

    var isMain: Bool { x == 0 && y == 0 }
  }

  struct State {
    let display: CGDirectDisplayID
    let identity: UUID
    let mode: CGDisplayMode
    var origin: Origin?

    var isConnected: Bool {
      CGDisplayIsActive(display) != 0 && CGDisplayIsInMirrorSet(display) == 0 &&
        DisplayModes.identity(for: display) == identity
    }

    func current() -> State? {
      guard isConnected, let mode = CGDisplayCopyDisplayMode(display) else { return nil }
      let actualOrigin = Origin(CGDisplayBounds(display).origin)
      if origin != nil && actualOrigin == nil { return nil }
      return State(display: display, identity: identity, mode: mode, origin: origin == nil ? nil : actualOrigin)
    }

    func matches(_ other: State) -> Bool {
      display == other.display && identity == other.identity &&
        Description(mode) == Description(other.mode) && origin == other.origin
    }
  }

  static func apply(_ states: [State], scope: CGConfigureOption) -> CGError {
    guard !states.isEmpty, states.allSatisfy(\.isConnected) else { return .illegalArgument }
    var config: CGDisplayConfigRef?
    let begin = CGBeginDisplayConfiguration(&config)
    guard begin == .success, let config = config else { return begin == .success ? .failure : begin }
    for state in states {
      let result = CGConfigureDisplayWithDisplayMode(config, state.display, state.mode, nil)
      guard result == .success else {
        CGCancelDisplayConfiguration(config)
        return result
      }
    }
    // Establish the primary display before assigning relative coordinates.
    for state in states.sorted(by: { $0.origin?.isMain == true && $1.origin?.isMain != true }) {
      guard let origin = state.origin else { continue }
      let result = CGConfigureDisplayOrigin(config, state.display, origin.x, origin.y)
      guard result == .success else {
        CGCancelDisplayConfiguration(config)
        return result
      }
    }
    return CGCompleteDisplayConfiguration(config, scope)
  }
}

final class DisplayModeMenu: NSObject, NSMenuDelegate {
  private struct Preview {
    let keep: () -> CGError?
    let revert: () -> CGError?
  }

  let menu = NSMenu()
  private var preview: Preview?
  private var confirmation: NSPanel?
  private var timeout: Timer?

  override init() {
    super.init()
    menu.delegate = self
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    for screen in NSScreen.screens {
      let display = screen.displayID
      guard CGDisplayIsInMirrorSet(display) == 0,
            DisplayManager.getDisplayById(display)?.isDummy != true,
            DisplayManager.getDisplayById(display)?.isVirtual != true,
            let identity = DisplayModes.identity(for: display) else { continue }
      let current = CGDisplayCopyDisplayMode(display)
      let modes = DisplayModes.available(for: display)
      guard !modes.isEmpty else { continue }
      let displayMenu = NSMenu()
      let displayName = DisplayManager.getDisplayById(display)?.name
      let title = displayName == "Unknown" ? screen.localizedName : displayName ?? screen.localizedName
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.submenu = displayMenu
      menu.addItem(item)
      let showLow = !prefs.bool(forKey: PrefKey.hideLowResolutionOption.rawValue)
      for hiDPI in [true, false] {
        let variants = modes.filter { candidate in
          DisplayModes.Description(candidate).isHiDPI == hiDPI &&
            (hiDPI || showLow || current.map { mode in DisplayModes.isSame(mode, candidate) } == true)
        }
        guard !variants.isEmpty else { continue }
        let heading = NSMenuItem(title: hiDPI ? "HiDPI" : "Standard", action: nil, keyEquivalent: "")
        displayMenu.addItem(heading)
        for mode in variants {
          let description = DisplayModes.Description(mode)
          let isCurrent = current.map { DisplayModes.isSame($0, mode) } == true
          let title = modes.contains { other in
            let alternate = DisplayModes.Description(other)
            return alternate != description && alternate.isHiDPI == hiDPI && alternate.title == description.title
          } ? "\(description.title) (\(description.pixelWidth) × \(description.pixelHeight) pixels)" : description.title
          let row = NSMenuItem(title: title, action: #selector(selectMode(_:)), keyEquivalent: "")
          row.target = self
          row.representedObject = DisplayModes.State(display: display, identity: identity, mode: mode)
          row.state = isCurrent ? .on : .off
          row.isEnabled = !isCurrent && preview == nil
          displayMenu.addItem(row)
        }
      }
    }
    if menu.items.isEmpty {
      menu.addItem(NSMenuItem(title: "No independent physical display available", action: nil, keyEquivalent: ""))
    }
  }

  @objc private func selectMode(_ item: NSMenuItem) {
    guard let choice = item.representedObject as? DisplayModes.State else { return }
    DispatchQueue.main.async { self.beginPreview([choice], title: "Keep this display mode?") }
  }

  var hasPreview: Bool { preview != nil }

  func beginPreview(_ requested: [DisplayModes.State], title: String) {
    guard preview == nil, !app.isSleep, !requested.isEmpty else { return }
    guard matchesTopology(requested) else {
      showError("The display configuration has changed.")
      return
    }
    let original = requested.compactMap { $0.current() }
    guard original.count == requested.count else {
      showError("The display configuration has changed.")
      return
    }
    guard zip(requested, original).contains(where: { !$0.matches($1) }) else { return }

    let result = DisplayModes.apply(requested, scope: .forAppOnly)
    guard result == .success else {
      showError("macOS could not apply the display configuration (\(result.rawValue)).")
      return
    }
    let applied = requested.compactMap { $0.current() }
    guard applied.count == requested.count, zip(requested, applied).allSatisfy({ $0.matches($1) }) else {
      let connected = original.filter(\.isConnected)
      _ = DisplayModes.apply(connected, scope: .forAppOnly)
      showError("macOS did not apply the requested display configuration.")
      return
    }

    let display = requested.first(where: { $0.origin?.isMain == true })?.display ?? requested[0].display
    trackPreview(for: display, title: title, keep: { [weak self] in
      guard let self = self, self.matchesTopology(applied), applied.allSatisfy(self.isPreviewActive) else { return nil }
      return DisplayModes.apply(applied, scope: .permanently)
    }, revert: { [weak self] in
      guard let self = self else { return nil }
      let restore = zip(original, applied).compactMap { original, applied in
        self.isPreviewActive(applied) ? original : nil
      }
      return restore.isEmpty ? nil : DisplayModes.apply(restore, scope: .forAppOnly)
    })
  }

  func trackPreview(for display: CGDirectDisplayID, title: String,
                    keep: @escaping () -> CGError?, revert: @escaping () -> CGError?) {
    preview = Preview(keep: keep, revert: revert)
    showConfirmation(for: display, title: title)
    let timer = Timer(timeInterval: 15, repeats: false) { [weak self] _ in self?.revertPreview() }
    RunLoop.main.add(timer, forMode: .common)
    timeout = timer
  }

  private func showConfirmation(for display: CGDirectDisplayID, title: String) {
    let screen = NSScreen.screens.first { $0.displayID == display } ?? NSScreen.main
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 110),
                        styleMask: [.titled], backing: .buffered, defer: false)
    panel.title = title
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.level = .statusBar
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    let message = NSTextField(wrappingLabelWithString: "The previous configuration will be restored after 15 seconds.")
    let revert = NSButton(title: "Revert", target: self, action: #selector(revertPreview))
    revert.keyEquivalent = "\u{1b}"
    let keep = NSButton(title: "Keep", target: self, action: #selector(keepPreview))
    keep.keyEquivalent = "\r"
    let stack = NSStackView(views: [message, NSStackView(views: [revert, keep])])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    if let content = panel.contentView {
      stack.translatesAutoresizingMaskIntoConstraints = false
      content.addSubview(stack)
      NSLayoutConstraint.activate([
        stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
        stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
        stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
        message.widthAnchor.constraint(equalTo: stack.widthAnchor)
      ])
    }
    if let visible = screen?.visibleFrame {
      panel.setFrameOrigin(NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.midY - panel.frame.height / 2))
    }
    confirmation = panel
    if #available(macOS 14, *) {
      NSApp.activate()
    } else {
      NSApp.activate(ignoringOtherApps: true)
    }
    panel.makeKeyAndOrderFront(nil)
  }

  @objc private func keepPreview() {
    guard let preview = preview else { return }
    guard let result = preview.keep() else { revertPreview(); return }
    if result == .success {
      finishPreview()
    } else {
      revertPreview()
      showError("macOS could not save the display configuration (\(result.rawValue)).")
    }
  }

  @objc func revertPreview() {
    restorePreview(reportFailure: true)
  }

  func restorePreview(reportFailure: Bool) {
    guard let preview = preview else { return }
    finishPreview()
    if let result = preview.revert(), result != .success, reportFailure {
      showError("macOS could not restore the previous display configuration (\(result.rawValue)).")
    }
  }

  private func matchesTopology(_ states: [DisplayModes.State]) -> Bool {
    if !states.contains(where: { $0.origin != nil }) { return true }
    guard let ids = DisplayModes.activeDisplayIDs() else { return false }
    return Set(ids) == Set(states.map(\.display))
  }

  private func isPreviewActive(_ state: DisplayModes.State) -> Bool {
    state.current().map(state.matches) == true
  }

  private func finishPreview() {
    preview = nil
    timeout?.invalidate()
    timeout = nil
    confirmation?.orderOut(nil)
    confirmation = nil
  }

  private func showError(_ message: String) {
    let alert = NSAlert()
    alert.messageText = message
    alert.runModal()
  }
}

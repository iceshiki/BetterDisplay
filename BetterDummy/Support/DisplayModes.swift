import AppKit
import ApplicationServices

enum DisplayModes {
  struct Description: Hashable {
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

  static func identity(for display: CGDirectDisplayID) -> UUID? {
    guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return nil }
    return UUID(uuidString: CFUUIDCreateString(nil, uuid) as String)
  }

  static func apply(_ mode: CGDisplayMode, to display: CGDirectDisplayID, scope: CGConfigureOption) -> CGError {
    var config: CGDisplayConfigRef?
    let begin = CGBeginDisplayConfiguration(&config)
    guard begin == .success, let config = config else { return begin == .success ? .failure : begin }
    let request = CGConfigureDisplayWithDisplayMode(config, display, mode, nil)
    guard request == .success else {
      CGCancelDisplayConfiguration(config)
      return request
    }
    return CGCompleteDisplayConfiguration(config, scope)
  }
}

final class DisplayModeMenu: NSObject, NSMenuDelegate {
  private struct Choice {
    let display: CGDirectDisplayID
    let identity: UUID
    let mode: CGDisplayMode
  }

  private struct Preview {
    let choice: Choice
    let original: CGDisplayMode
    let applied: CGDisplayMode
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
          row.representedObject = Choice(display: display, identity: identity, mode: mode)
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
    guard let choice = item.representedObject as? Choice else { return }
    DispatchQueue.main.async { self.beginPreview(choice) }
  }

  private func beginPreview(_ choice: Choice) {
    guard preview == nil, !app.isSleep, isCurrentDisplay(choice),
          let original = CGDisplayCopyDisplayMode(choice.display),
          !DisplayModes.isSame(original, choice.mode) else { return }

    let result = DisplayModes.apply(choice.mode, to: choice.display, scope: .forAppOnly)
    guard result == .success else {
      showError("macOS could not apply this display mode (\(result.rawValue)).")
      return
    }
    // macOS may canonicalize the mode ID. Retain what the system actually applied.
    guard let applied = CGDisplayCopyDisplayMode(choice.display),
          DisplayModes.Description(applied) == DisplayModes.Description(choice.mode) else {
      if isCurrentDisplay(choice) {
        _ = DisplayModes.apply(original, to: choice.display, scope: .forAppOnly)
      }
      showError("macOS did not apply the selected display mode.")
      return
    }

    preview = Preview(choice: choice, original: original, applied: applied)
    showConfirmation(for: choice.display)
    let timer = Timer(timeInterval: 15, repeats: false) { [weak self] _ in self?.revertPreview() }
    RunLoop.main.add(timer, forMode: .common)
    timeout = timer
  }

  private func isCurrentDisplay(_ choice: Choice) -> Bool {
    CGDisplayIsActive(choice.display) != 0 && CGDisplayIsInMirrorSet(choice.display) == 0 &&
      DisplayModes.identity(for: choice.display) == choice.identity
  }

  private func showConfirmation(for display: CGDirectDisplayID) {
    let screen = NSScreen.screens.first { $0.displayID == display } ?? NSScreen.main
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 110),
                        styleMask: [.titled], backing: .buffered, defer: false)
    panel.title = "Keep this display mode?"
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.level = .statusBar
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    let message = NSTextField(wrappingLabelWithString: "The previous mode will be restored after 15 seconds.")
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
    guard isPreviewActive(preview) else { finishPreview(); return }
    let result = DisplayModes.apply(preview.applied, to: preview.choice.display, scope: .permanently)
    if result == .success {
      finishPreview()
    } else {
      revertPreview()
      showError("macOS could not save this display mode (\(result.rawValue)).")
    }
  }

  @objc func revertPreview() {
    guard let preview = preview else { return }
    finishPreview()
    guard isPreviewActive(preview) else { return }
    let display = preview.choice.display
    let result = DisplayModes.apply(preview.original, to: display, scope: .forAppOnly)
    if result != .success {
      showError("macOS could not restore the previous mode (\(result.rawValue)).")
    }
  }

  private func isPreviewActive(_ preview: Preview) -> Bool {
    guard isCurrentDisplay(preview.choice), let active = CGDisplayCopyDisplayMode(preview.choice.display) else { return false }
    return DisplayModes.isSame(active, preview.applied)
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

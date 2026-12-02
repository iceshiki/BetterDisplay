import AppKit

private final class DimmingOverlay: NSPanel {
  init(screen: NSScreen) {
    super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
               backing: .buffered, defer: false)
    setFrame(screen.frame, display: false)
    backgroundColor = .black
    isOpaque = false
    hasShadow = false
    ignoresMouseEvents = true
    hidesOnDeactivate = false
    sharingType = .none
    level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

final class ExtraDimming: NSObject {
  private static let maximum = 95
  private var levels: [CGDirectDisplayID: Int] = [:]
  private var overlays: [CGDirectDisplayID: DimmingOverlay] = [:]

  private let displayPicker = NSPopUpButton()
  private let slider = NSSlider(value: 0, minValue: 0, maxValue: Double(maximum), target: nil, action: nil)
  private let valueLabel = NSTextField(labelWithString: "0%")
  private var controls: NSWindow?

  var eligibleScreens: [NSScreen] {
    NSScreen.screens.filter { CGDisplayIsInMirrorSet($0.displayID) == 0 }
  }

  private var selectedDisplay: CGDirectDisplayID? {
    displayPicker.selectedItem?.representedObject as? CGDirectDisplayID
  }

  func setDimming(_ amount: Int, for display: CGDirectDisplayID) {
    guard let screen = eligibleScreens.first(where: { $0.displayID == display }) else { return }
    let amount = min(max(amount, 0), Self.maximum)
    guard amount > 0 else {
      levels.removeValue(forKey: display)
      overlays.removeValue(forKey: display)?.orderOut(nil)
      return
    }

    let overlay = overlays[display] ?? DimmingOverlay(screen: screen)
    levels[display] = amount
    overlays[display] = overlay
    overlay.setFrame(screen.frame, display: false)
    overlay.alphaValue = CGFloat(amount) / 100
    if !overlay.isVisible {
      overlay.orderFrontRegardless()
    }
  }

  func resetAll() {
    for overlay in overlays.values {
      overlay.orderOut(nil)
    }
    overlays.removeAll()
    levels.removeAll()
    updateSlider()
  }

  @objc func screensChanged() {
    let screens = eligibleScreens
    let activeIDs = Set(screens.map(\.displayID))
    for (id, amount) in Array(levels) {
      if activeIDs.contains(id) {
        setDimming(amount, for: id)
      } else {
        levels.removeValue(forKey: id)
        overlays.removeValue(forKey: id)?.orderOut(nil)
      }
    }
    if controls != nil {
      updateDisplayPicker(screens)
    }
  }

  @objc func showControls(_: Any?) {
    if controls == nil {
      let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 370, height: 145),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
      window.title = "Extra Dimming"
      window.isReleasedWhenClosed = false
      window.hidesOnDeactivate = false

      displayPicker.target = self
      displayPicker.action = #selector(updateSlider)
      displayPicker.setAccessibilityLabel("Display")
      slider.target = self
      slider.action = #selector(sliderChanged)
      slider.isContinuous = true
      slider.setAccessibilityLabel("Extra dimming")

      let sliderRow = NSStackView(views: [slider, valueLabel])
      sliderRow.spacing = 10
      valueLabel.widthAnchor.constraint(equalToConstant: 38).isActive = true
      let resetButton = NSButton(title: "Reset All", target: self, action: #selector(resetAllFromControl))
      let stack = NSStackView(views: [displayPicker, sliderRow, resetButton])
      stack.orientation = .vertical
      stack.alignment = .leading
      stack.spacing = 12
      stack.translatesAutoresizingMaskIntoConstraints = false
      if let content = window.contentView {
        content.addSubview(stack)
        NSLayoutConstraint.activate([
          stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
          stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
          stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
          displayPicker.widthAnchor.constraint(equalTo: stack.widthAnchor),
          sliderRow.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
      }
      window.center()
      controls = window
    }

    updateDisplayPicker(eligibleScreens)
    if #available(macOS 14, *) {
      NSApp.activate()
    } else {
      NSApp.activate(ignoringOtherApps: true)
    }
    controls?.makeKeyAndOrderFront(nil)
  }

  private func updateDisplayPicker(_ screens: [NSScreen]) {
    let previous = selectedDisplay
    displayPicker.removeAllItems()
    for (index, screen) in screens.enumerated() {
      displayPicker.addItem(withTitle: "\(index + 1). \(screen.localizedName)")
      displayPicker.lastItem?.representedObject = screen.displayID
      if screen.displayID == previous {
        displayPicker.selectItem(at: index)
      }
    }
    if screens.isEmpty {
      displayPicker.addItem(withTitle: "No independent display available")
    }
    displayPicker.isEnabled = !screens.isEmpty
    updateSlider()
  }

  @objc private func updateSlider() {
    slider.isEnabled = selectedDisplay != nil
    let level = selectedDisplay.flatMap { levels[$0] } ?? 0
    slider.integerValue = level
    valueLabel.stringValue = "\(level)%"
  }

  @objc private func sliderChanged() {
    if let id = selectedDisplay {
      setDimming(slider.integerValue, for: id)
    }
    updateSlider()
  }

  @objc func resetAllFromControl(_: Any?) {
    resetAll()
  }
}

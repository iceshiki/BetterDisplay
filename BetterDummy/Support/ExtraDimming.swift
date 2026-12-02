import AppKit
import ApplicationServices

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
  private let keyToggle = NSButton(checkboxWithTitle: "Use brightness keys (5% per press)", target: nil, action: nil)
  private lazy var brightnessKeys = BrightnessKeys(canAdjust: { [weak self] in
    self?.keyboardDisplay != nil
  }, adjust: { [weak self] step in
    self?.adjustFromKeyboard(by: step)
  })

  var eligibleScreens: [NSScreen] {
    NSScreen.screens.filter { CGDisplayIsInMirrorSet($0.displayID) == 0 }
  }

  private var selectedDisplay: CGDirectDisplayID? {
    displayPicker.selectedItem?.representedObject as? CGDirectDisplayID
  }

  private var keyboardDisplay: CGDirectDisplayID? {
    if controls?.isKeyWindow == true, let display = selectedDisplay { return display }
    let screens = eligibleScreens
    return (screens.first { CGDisplayIsBuiltin($0.displayID) != 0 } ?? screens.first)?.displayID
  }

  func restoreBrightnessKeys() {
    if prefs.bool(forKey: PrefKey.useBrightnessKeys.rawValue) {
      _ = brightnessKeys.start()
    }
  }

  func disableBrightnessKeys() {
    brightnessKeys.stop()
    prefs.removeObject(forKey: PrefKey.useBrightnessKeys.rawValue)
    keyToggle.state = .off
  }

  @objc private func toggleBrightnessKeys() {
    guard keyToggle.state == .on else {
      disableBrightnessKeys()
      return
    }
    if brightnessKeys.start() {
      prefs.set(true, forKey: PrefKey.useBrightnessKeys.rawValue)
      return
    }
    keyToggle.state = .off
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    let trusted = AXIsProcessTrustedWithOptions(options)
    let alert = NSAlert()
    alert.messageText = "Brightness keys are unavailable"
    alert.informativeText = trusted
      ? "macOS did not allow access to the brightness keys. Try enabling this option again."
      : "Allow BetterDummy in System Settings under Privacy & Security → Accessibility, then enable this option again."
    if let controls = controls {
      alert.beginSheetModal(for: controls)
    }
  }

  private func adjustFromKeyboard(by step: Int) {
    guard let display = keyboardDisplay else { return }
    let native = NativeBrightness.value(for: display)
    let amount = levels[display, default: 0]
    if let native = native {
      let position = amount > 0 ? -amount : NativeBrightness.position(for: native)
      setCombinedBrightness(position + step, native: native, for: display)
    } else {
      setDimming(amount - step, for: display)
    }
    if display == selectedDisplay { updateSlider() }
  }

  private func setCombinedBrightness(_ position: Int, native: Double, for display: CGDirectDisplayID) {
    let desired = NativeBrightness.brightness(for: position)
    // Apply the backlight before changing the overlay so a rejected write preserves the current setting.
    guard abs(desired - native) < 0.001 || NativeBrightness.set(desired, for: display) else { return }
    setDimming(-max(-Self.maximum, position), for: display)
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
      let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 370, height: 168),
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
      keyToggle.target = self
      keyToggle.action = #selector(toggleBrightnessKeys)

      let sliderRow = NSStackView(views: [slider, valueLabel])
      sliderRow.spacing = 10
      valueLabel.widthAnchor.constraint(equalToConstant: 130).isActive = true
      let resetButton = NSButton(title: "Reset All", target: self, action: #selector(resetAllFromControl))
      let stack = NSStackView(views: [displayPicker, sliderRow, keyToggle, resetButton])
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
    keyToggle.state = brightnessKeys.isEnabled ? .on : .off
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
    if let native = selectedDisplay.flatMap(NativeBrightness.value(for:)) {
      slider.minValue = -Double(Self.maximum)
      slider.maxValue = Double(NativeBrightness.hardwareSpan)
      slider.setAccessibilityLabel("Brightness")
      slider.integerValue = level > 0 ? -level : NativeBrightness.position(for: native)
      valueLabel.stringValue = level > 0 ? "\(level)% extra dimming" : "\(Int((native * 100).rounded()))% backlight"
    } else {
      slider.minValue = -Double(Self.maximum)
      slider.maxValue = 0
      slider.setAccessibilityLabel("Extra dimming")
      slider.integerValue = -level
      valueLabel.stringValue = "\(level)% extra dimming"
    }
  }

  @objc private func sliderChanged() {
    if let id = selectedDisplay {
      if slider.maxValue > 0 {
        if let native = NativeBrightness.value(for: id) {
          setCombinedBrightness(slider.integerValue, native: native, for: id)
        }
      } else {
        setDimming(-slider.integerValue, for: id)
      }
    }
    updateSlider()
  }

  @objc func resetAllFromControl(_: Any?) {
    resetAll()
  }
}

import AppKit

final class DDCControls: NSObject {
  let view = NSStackView()
  private let queue: DispatchQueue
  private let contrast = NSSlider(value: 0, minValue: 0, maxValue: 100, target: nil, action: nil)
  private let volume = NSSlider(value: 0, minValue: 0, maxValue: 100, target: nil, action: nil)
  private let input = NSPopUpButton()
  private let switchInput = NSButton(title: "Switch Input", target: nil, action: nil)
  private let status = NSTextField(wrappingLabelWithString: "")
  private let contrastRow = NSStackView()
  private let volumeRow = NSStackView()
  private let inputRow = NSStackView()
  private var display: CGDirectDisplayID?
  private var endpoint: DDCBrightness.Endpoint?
  private var values: [DDCBrightness.Feature: DDCBrightness.Value] = [:]
  private var generation = 0
  private var work: DispatchWorkItem?

  init(queue: DispatchQueue) {
    self.queue = queue
    super.init()
    view.orientation = .vertical
    view.alignment = .leading
    view.spacing = 8
    configure(contrastRow, title: "Contrast", control: contrast)
    configure(volumeRow, title: "Monitor volume", control: volume)
    configure(inputRow, title: "Input", control: input)
    inputRow.addArrangedSubview(switchInput)
    input.target = self
    input.action = #selector(inputChanged)
    switchInput.target = self
    switchInput.action = #selector(applyInput)
    [contrastRow, volumeRow, inputRow, status].forEach { view.addArrangedSubview($0) }
    view.isHidden = true
  }

  private func configure(_ row: NSStackView, title: String, control: NSControl) {
    let label = NSTextField(labelWithString: title)
    label.widthAnchor.constraint(equalToConstant: 105).isActive = true
    control.setAccessibilityLabel(title)
    control.widthAnchor.constraint(greaterThanOrEqualToConstant: 135).isActive = true
    row.addArrangedSubview(label)
    row.addArrangedSubview(control)
    row.spacing = 8
    row.isHidden = true
    if let slider = control as? NSSlider {
      slider.target = self
      slider.action = #selector(applySlider(_:))
      slider.isContinuous = false
    }
  }

  func update(display: CGDirectDisplayID?, endpoint: DDCBrightness.Endpoint?) {
    let id = endpoint == nil ? nil : display
    guard self.display != id else { return }
    self.display = id
    self.endpoint = endpoint
    generation += 1
    let generation = generation
    work?.cancel()
    work = nil
    values.removeAll()
    contrastRow.isHidden = true
    volumeRow.isHidden = true
    inputRow.isHidden = true
    view.isHidden = id == nil
    guard let id = id, let endpoint = endpoint else { return }
    status.stringValue = "Checking monitor controls…"
    status.isHidden = false
    let work = DispatchWorkItem { [weak self] in
      let controls = endpoint.controls(for: id)
      DispatchQueue.main.async {
        guard let self = self, self.generation == generation else { return }
        self.work = nil
        self.show(controls)
      }
    }
    self.work = work
    queue.async(execute: work)
  }

  private func show(_ controls: DDCBrightness.Controls?) {
    values[.contrast] = controls?.contrast
    values[.volume] = controls?.volume
    values[.input] = controls?.input
    contrastRow.isHidden = controls?.contrast == nil
    volumeRow.isHidden = controls?.volume == nil
    contrast.integerValue = controls?.contrast?.percent ?? 0
    volume.integerValue = controls?.volume?.percent ?? 0
    input.removeAllItems()
    if let inputs = controls?.inputs, !inputs.isEmpty, let current = controls?.input?.current {
      // A reported current input may be omitted from the switchable list.
      if !inputs.contains(current) {
        input.addItem(withTitle: "Current (0x\(String(current, radix: 16, uppercase: true)))")
      }
      for code in inputs {
        input.addItem(withTitle: Self.inputName(code))
        input.lastItem?.representedObject = code
        if code == current { input.select(input.lastItem) }
      }
    }
    inputRow.isHidden = input.numberOfItems == 0
    refreshEnabled()
    status.stringValue = contrastRow.isHidden && volumeRow.isHidden && inputRow.isHidden
      ? "No additional controls reported by this monitor."
      : ""
    status.isHidden = status.stringValue.isEmpty
  }

  private static func inputName(_ input: UInt16) -> String {
    switch input {
    case 0x01: return "VGA 1"
    case 0x03: return "DVI 1"
    case 0x0f: return "DisplayPort 1"
    case 0x10: return "DisplayPort 2"
    case 0x11: return "HDMI 1"
    case 0x12: return "HDMI 2"
    case 0x1b: return "USB-C"
    default: return "Input 0x\(String(input, radix: 16, uppercase: true))"
    }
  }

  private var selectedInput: UInt16? {
    input.selectedItem?.representedObject as? UInt16
  }

  @objc private func inputChanged() {
    refreshEnabled()
  }

  private func refreshEnabled() {
    let ready = work == nil
    contrast.isEnabled = ready
    volume.isEnabled = ready
    input.isEnabled = ready
    switchInput.isEnabled = ready && selectedInput.map { $0 != values[.input]?.current } == true
  }

  @objc private func applySlider(_ sender: NSSlider) {
    let feature: DDCBrightness.Feature = sender === contrast ? .contrast : .volume
    guard let value = values[feature] else { return }
    let rawValue = value.rawValue(at: sender.integerValue)
    if rawValue == value.current {
      sender.integerValue = value.percent
    } else {
      apply(rawValue, to: feature)
    }
  }

  @objc private func applyInput() {
    if let code = selectedInput { apply(code, to: .input) }
  }

  private func apply(_ rawValue: UInt16, to feature: DDCBrightness.Feature) {
    guard work == nil, let display = display, let endpoint = endpoint,
          let oldValue = values[feature], rawValue != oldValue.current else { return }
    let generation = generation
    let work = DispatchWorkItem { [weak self] in
      let success = endpoint.write(rawValue, to: display, feature: feature)
      DispatchQueue.main.async {
        guard let self = self, self.generation == generation else { return }
        self.work = nil
        let value = success ? DDCBrightness.Value(current: rawValue, maximum: oldValue.maximum) : oldValue
        self.values[feature] = value
        switch feature {
        case .contrast: self.contrast.integerValue = value.percent
        case .volume: self.volume.integerValue = value.percent
        case .input:
          if !success {
            let item = self.input.itemArray.first { $0.representedObject as? UInt16 == value.current }
            self.input.select(item ?? self.input.item(at: 0))
          }
        case .brightness: break
        }
        self.status.stringValue = success ? "" : "The monitor did not accept the command."
        self.status.isHidden = success
        self.refreshEnabled()
      }
    }
    self.work = work
    refreshEnabled()
    queue.async(execute: work)
  }
}

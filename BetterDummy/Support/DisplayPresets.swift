import AppKit

struct DisplayPreset: Codable {
  struct Entry: Codable {
    let identity: UUID
    let mode: DisplayModes.Description
    let origin: DisplayModes.Origin
  }

  let id: UUID
  let name: String
  let entries: [Entry]

  func resolve(in states: [DisplayModes.State], available: (CGDirectDisplayID) -> [CGDisplayMode]) -> [DisplayModes.State]? {
    let identities = Set(entries.map(\.identity))
    guard !entries.isEmpty, identities.count == entries.count,
          states.count == entries.count, identities == Set(states.map(\.identity)),
          entries.filter({ $0.origin.isMain }).count == 1 else { return nil }

    var requested: [DisplayModes.State] = []
    for entry in entries {
      guard let display = states.first(where: { $0.identity == entry.identity }),
            let mode = available(display.display).first(where: { DisplayModes.Description($0) == entry.mode }) else {
        return nil
      }
      requested.append(.init(display: display.display, identity: entry.identity, mode: mode, origin: entry.origin))
    }
    return requested
  }
}

final class DisplayPresetMenu: NSObject, NSMenuDelegate {
  let menu = NSMenu()
  private let modes: DisplayModeMenu
  private let defaults: UserDefaults
  private let key = PrefKey.displayPresets.rawValue

  init(modes: DisplayModeMenu, defaults: UserDefaults) {
    self.modes = modes
    self.defaults = defaults
    super.init()
    menu.delegate = self
  }

  private var presets: [DisplayPreset] {
    get {
      guard let data = defaults.data(forKey: key) else { return [] }
      return (try? PropertyListDecoder().decode([DisplayPreset].self, from: data)) ?? []
    }
    set {
      if let data = try? PropertyListEncoder().encode(newValue) {
        defaults.set(data, forKey: key)
      }
    }
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    menu.addItem(makeItem("Save Current Configuration…", action: #selector(savePreset)))
    let saved = presets
    guard !saved.isEmpty else { return }
    menu.addItem(.separator())
    let apply = NSMenu()
    let remove = NSMenu()
    for preset in saved.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
      apply.addItem(makeItem(preset.name, action: #selector(applyPreset(_:)), preset: preset))
      remove.addItem(makeItem(preset.name, action: #selector(removePreset(_:)), preset: preset))
    }
    let applyItem = NSMenuItem(title: "Apply Preset", action: nil, keyEquivalent: "")
    applyItem.submenu = apply
    menu.addItem(applyItem)
    let removeItem = NSMenuItem(title: "Delete Preset", action: nil, keyEquivalent: "")
    removeItem.submenu = remove
    menu.addItem(removeItem)
  }

  private func makeItem(_ title: String, action: Selector, preset: DisplayPreset? = nil) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    item.representedObject = preset
    return item
  }

  private func currentConfiguration() -> [DisplayModes.State]? {
    guard let ids = DisplayModes.activeDisplayIDs() else { return nil }
    var states: [DisplayModes.State] = []
    for id in ids {
      guard CGDisplayIsInMirrorSet(id) == 0,
            let display = DisplayManager.getDisplayById(id), !display.isDummy, !display.isVirtual,
            let identity = DisplayModes.identity(for: id),
            let mode = CGDisplayCopyDisplayMode(id),
            let origin = DisplayModes.Origin(CGDisplayBounds(id).origin) else { return nil }
      states.append(.init(display: id, identity: identity, mode: mode, origin: origin))
    }
    guard states.filter({ $0.origin?.isMain == true }).count == 1,
          states.count == Set(states.map(\.identity)).count else { return nil }
    return states
  }

  @objc private func savePreset() {
    guard !modes.hasPreview else { return showMessage("Confirm or revert the current preview before saving a preset.") }
    let prompt = NSAlert()
    prompt.messageText = "Save Display Preset"
    let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
    name.placeholderString = "Preset name"
    prompt.accessoryView = name
    prompt.window.initialFirstResponder = name
    prompt.addButton(withTitle: "Save")
    prompt.addButton(withTitle: "Cancel")
    guard prompt.runModal() == .alertFirstButtonReturn else { return }
    let title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return showMessage("Enter a name for the display preset.") }
    guard !presets.contains(where: { $0.name.caseInsensitiveCompare(title) == .orderedSame }) else {
      return showMessage("A preset with this name already exists.")
    }
    guard !modes.hasPreview, let states = currentConfiguration() else {
      return showMessage("Presets require independent physical displays.")
    }
    let entries = states.compactMap { state in
      state.origin.map { DisplayPreset.Entry(identity: state.identity, mode: DisplayModes.Description(state.mode), origin: $0) }
    }
    presets.append(DisplayPreset(id: UUID(), name: title, entries: entries))
  }

  @objc private func applyPreset(_ item: NSMenuItem) {
    guard let preset = item.representedObject as? DisplayPreset else { return }
    DispatchQueue.main.async {
      guard !self.modes.hasPreview else {
        self.showMessage("Confirm or revert the current display preview first.")
        return
      }
      guard let states = self.currentConfiguration(),
            let requested = preset.resolve(in: states, available: DisplayModes.available(for:)) else {
        self.showMessage("Connect the displays used by this preset and ensure their saved modes are available.")
        return
      }
      self.modes.beginPreview(requested, title: "Keep this display preset?")
    }
  }

  @objc private func removePreset(_ item: NSMenuItem) {
    guard let preset = item.representedObject as? DisplayPreset else { return }
    let alert = NSAlert()
    alert.messageText = "Delete “\(preset.name)”?"
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Delete")
    if alert.runModal() == .alertSecondButtonReturn {
      presets.removeAll { $0.id == preset.id }
    }
  }

  private func showMessage(_ message: String) {
    let alert = NSAlert()
    alert.messageText = message
    alert.runModal()
  }
}

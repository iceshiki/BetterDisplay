import AppKit

enum DisplayMirroring {
  struct DisplayRef {
    let id: CGDirectDisplayID
    private let identity: UUID

    init?(_ id: CGDirectDisplayID) {
      guard CGDisplayIsOnline(id) != 0, let identity = DisplayModes.identity(for: id) else { return nil }
      self.id = id
      self.identity = identity
    }

    var isConnected: Bool {
      CGDisplayIsOnline(id) != 0 && DisplayModes.identity(for: id) == identity
    }

    var isIndependent: Bool { isConnected && CGDisplayIsInMirrorSet(id) == 0 }
  }

  struct Pair {
    let source: DisplayRef
    let target: DisplayRef

    var isMirroring: Bool {
      source.isConnected && target.isConnected && CGDisplayMirrorsDisplay(target.id) == source.id
    }

    func matches(enabled: Bool) -> Bool {
      enabled ? isMirroring : (source.isIndependent && target.isIndependent)
    }

    func configure(enabled: Bool, scope: CGConfigureOption) -> CGError {
      guard source.id != target.id, source.isConnected, target.isConnected else { return .illegalArgument }
      var config: CGDisplayConfigRef?
      let start = CGBeginDisplayConfiguration(&config)
      guard start == .success, let config = config else { return start == .success ? .failure : start }
      let setup = CGConfigureDisplayMirrorOfDisplay(config, target.id, enabled ? source.id : kCGNullDirectDisplay)
      guard setup == .success else {
        CGCancelDisplayConfiguration(config)
        return setup
      }
      return CGCompleteDisplayConfiguration(config, scope)
    }
  }
}

final class VirtualDisplayMirroring: NSObject {
  private struct Selection {
    let pair: DisplayMirroring.Pair
    let start: Bool
  }

  private let confirmation: DisplayModeMenu
  private var confirmedMirrors: [CGDirectDisplayID: DisplayMirroring.Pair] = [:]

  init(confirmation: DisplayModeMenu) {
    self.confirmation = confirmation
  }

  func submenu(for dummy: Dummy) -> NSMenuItem? {
    guard let virtual = DisplayMirroring.DisplayRef(dummy.displayIdentifier) else { return nil }

    let menu = NSMenu()
    for display in DisplayManager.getDisplays().sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
      where !display.isDummy && !display.isVirtual && display.identifier != virtual.id {
      guard let physical = DisplayMirroring.DisplayRef(display.identifier) else { continue }
      let physicalSource = DisplayMirroring.Pair(source: physical, target: virtual)
      let virtualSource = DisplayMirroring.Pair(source: virtual, target: physical)
      if physicalSource.isMirroring || virtualSource.isMirroring {
        menu.addItem(item("Stop Mirroring with \(display.name)", pair: physicalSource.isMirroring ? physicalSource : virtualSource, start: false))
      } else if virtual.isIndependent && physical.isIndependent {
        let directions = NSMenu()
        directions.addItem(item("Mirror Physical Display to Virtual Display", pair: physicalSource, start: true))
        directions.addItem(item("Mirror Virtual Display to Physical Display", pair: virtualSource, start: true))
        let physicalItem = NSMenuItem(title: display.name, action: nil, keyEquivalent: "")
        physicalItem.submenu = directions
        menu.addItem(physicalItem)
      }
    }

    guard !menu.items.isEmpty else { return nil }
    let parent = NSMenuItem(title: "Mirroring", action: nil, keyEquivalent: "")
    parent.submenu = menu
    return parent
  }

  private func item(_ title: String, pair: DisplayMirroring.Pair, start: Bool) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: #selector(select(_:)), keyEquivalent: "")
    item.target = self
    item.representedObject = Selection(pair: pair, start: start)
    return item
  }

  @objc private func select(_ item: NSMenuItem) {
    guard let selection = item.representedObject as? Selection else { return }
    DispatchQueue.main.async { self.preview(selection.pair, enabled: selection.start) }
  }

  func preview(_ pair: DisplayMirroring.Pair, enabled: Bool) {
    guard !app.isSleep, !confirmation.hasPreview else { return }
    guard pair.matches(enabled: !enabled) else { return }
    if !enabled && DisplayManager.getDisplays().contains(where: {
      $0.identifier != pair.target.id && CGDisplayMirrorsDisplay($0.identifier) == pair.source.id
    }) {
      showError("Separate this display from the mirror group in System Settings.")
      return
    }

    let result = pair.configure(enabled: enabled, scope: .forAppOnly)
    guard result == .success else {
      showError("macOS could not change mirroring (\(result.rawValue)).")
      return
    }
    guard pair.matches(enabled: enabled) else {
      _ = pair.configure(enabled: !enabled, scope: .forAppOnly)
      showError("macOS did not apply the selected mirroring configuration.")
      return
    }
    confirmation.trackPreview(for: pair.source.id, title: "Keep this mirroring configuration?", keep: { [weak self] in
      guard let self = self, pair.matches(enabled: enabled) else { return nil }
      let result = pair.configure(enabled: enabled, scope: .forSession)
      if result == .success {
        self.confirmedMirrors[pair.target.id] = enabled ? pair : nil
      }
      return result
    }, revert: {
      guard pair.matches(enabled: enabled) else { return nil }
      return pair.configure(enabled: !enabled, scope: .forAppOnly)
    })
  }

  func stopConfirmedMirrors() {
    for pair in confirmedMirrors.values where pair.isMirroring {
      _ = pair.configure(enabled: false, scope: .forSession)
    }
    confirmedMirrors.removeAll()
  }

  private func showError(_ message: String) {
    let alert = NSAlert()
    alert.messageText = message
    alert.runModal()
  }
}

import AppKit
import ApplicationServices
import IOKit.hidsystem

final class BrightnessKeys {
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  private let canAdjust: () -> Bool
  private let adjust: (Int) -> Void

  var isEnabled: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

  init(canAdjust: @escaping () -> Bool, adjust: @escaping (Int) -> Void) {
    self.canAdjust = canAdjust
    self.adjust = adjust
  }

  deinit { stop() }

  func start() -> Bool {
    if isEnabled { return true }
    stop()
    guard AXIsProcessTrusted(),
          let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                      options: .defaultTap, eventsOfInterest: 1 << UInt64(NSEvent.EventType.systemDefined.rawValue),
                                      callback: { _, type, event, context in
      guard let context = context else { return Unmanaged.passUnretained(event) }
      let keys = Unmanaged<BrightnessKeys>.fromOpaque(context).takeUnretainedValue()
      return keys.handle(type, event)
    }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
          let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return false }

    self.tap = tap
    self.source = source
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    return isEnabled
  }

  func stop() {
    if let tap = tap { CFMachPortInvalidate(tap) }
    if let source = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    tap = nil
    source = nil
  }

  static func adjustment(for data: Int) -> Int? {
    let key = (data >> 16) & 0xffff
    let state = (data >> 8) & 0xff
    guard state == NX_KEYDOWN || state == NX_KEYUP else { return nil }
    switch key {
    case Int(NX_KEYTYPE_BRIGHTNESS_UP): return state == NX_KEYDOWN ? 5 : 0
    case Int(NX_KEYTYPE_BRIGHTNESS_DOWN): return state == NX_KEYDOWN ? -5 : 0
    default: return nil
    }
  }

  private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
    // Let macOS handle modified brightness shortcuts and all other media keys.
    let passthrough = Unmanaged.passUnretained(event)
    guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
          let media = NSEvent(cgEvent: event), media.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS,
          media.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
          let step = Self.adjustment(for: media.data1), canAdjust() else { return passthrough }
    if step != 0 {
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.isEnabled else { return }
        self.adjust(step)
      }
    }
    return nil
  }
}

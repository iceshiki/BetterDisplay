import Foundation

@main
enum DDCBrightnessChecks {
  static func main() {
    precondition(DDCBrightness.brightnessPacket() == [0x82, 0x01, 0x10, 0xac])
    precondition(DDCBrightness.brightnessPacket(value: 0x0102) == [0x84, 0x03, 0x10, 0x01, 0x02, 0xab])
    precondition(DDCBrightness.brightnessPacket(value: 0x00a8).last == 0)

    let valid = reply(max: 300, value: 150)
    let value = DDCBrightness.brightnessReply(valid)
    precondition(value == .init(current: 150, maximum: 300))
    precondition(value?.percent == 50)
    precondition(value?.rawValue(at: -95) == 1)
    precondition(value?.rawValue(at: 0) == 1)
    precondition(value?.rawValue(at: 55) == 165)
    precondition(value?.rawValue(at: 100) == 300)
    precondition(DDCBrightness.brightnessReply(reply(max: 10, value: 11)) == nil)
    precondition(DDCBrightness.brightnessReply(reply(max: 0, value: 0)) == nil)
    precondition(DDCBrightness.brightnessReply(reply(max: 100, value: 10, code: 0x12)) == nil)
    precondition(DDCBrightness.brightnessReply(reply(max: 100, value: 10, status: 1)) == nil)
    precondition(DDCBrightness.brightnessReply(Array(valid.dropLast())) == nil)
    var corrupted = valid
    corrupted[9] ^= 1
    precondition(DDCBrightness.brightnessReply(corrupted) == nil)

    let firstEDID = edid(serial: 0x78563412)
    let first = DDCBrightness.Identity(edid: firstEDID)!
    let second = DDCBrightness.Identity(edid: edid(serial: 1))!
    precondition(first.vendor == 0x10ac && first.model == 0x3210 && first.serial == 0x78563412)
    precondition(DDCBrightness.matchingChannel(for: 0, displays: [first, second], channels: [second, first]) == 1)
    precondition(DDCBrightness.matchingChannel(for: 0, displays: [first, first], channels: [first]) == nil)
    precondition(DDCBrightness.matchingChannel(for: 0, displays: [first], channels: [first, first]) == nil)
    precondition(DDCBrightness.matchingChannel(for: 0, displays: [first], channels: [second]) == nil)
    var corruptedEDID = firstEDID
    corruptedEDID[10] ^= 1
    precondition(DDCBrightness.Identity(edid: corruptedEDID) == nil)
    precondition(DDCBrightness.discover(targets: []).isEmpty)
    print("DDC/CI packets, hardware scaling, EDID identity and ambiguous-channel handling passed")
  }

  private static func reply(max: UInt16, value: UInt16, code: UInt8 = 0x10, status: UInt8 = 0) -> [UInt8] {
    let bytes: [UInt8] = [0x6e, 0x88, 0x02, status, code, 0, UInt8(max >> 8), UInt8(truncatingIfNeeded: max),
                          UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]
    return bytes + [bytes.reduce(0x50, ^)]
  }

  private static func edid(serial: UInt32) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 128)
    bytes.replaceSubrange(0..<12, with: [0, 255, 255, 255, 255, 255, 255, 0, 0x10, 0xac, 0x10, 0x32])
    for index in 0..<4 {
      bytes[12 + index] = UInt8(truncatingIfNeeded: serial >> (8 * index))
    }
    bytes[127] = 0 &- bytes.reduce(UInt8(0), &+)
    return bytes
  }
}

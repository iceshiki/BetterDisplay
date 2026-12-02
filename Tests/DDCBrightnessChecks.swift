import Foundation

@main
enum DDCBrightnessChecks {
  static func main() {
    precondition(DDCBrightness.featurePacket(.brightness) == [0x82, 0x01, 0x10, 0xac])
    precondition(DDCBrightness.featurePacket(.brightness, value: 0x0102) == [0x84, 0x03, 0x10, 0x01, 0x02, 0xab])
    precondition(DDCBrightness.featurePacket(.brightness, value: 0x00a8).last == 0)

    let valid = reply(max: 300, value: 150)
    let value = DDCBrightness.featureReply(valid, for: .brightness)
    precondition(value == .init(current: 150, maximum: 300))
    precondition(value?.percent == 50)
    precondition(value?.rawValue(at: -95, minimum: 1) == 1)
    precondition(value?.rawValue(at: 0) == 0)
    precondition(value?.rawValue(at: 55) == 165)
    precondition(value?.rawValue(at: 100) == 300)
    precondition(DDCBrightness.featureReply(reply(max: 10, value: 11), for: .brightness) == nil)
    precondition(DDCBrightness.featureReply(reply(max: 0, value: 0), for: .brightness) == nil)
    precondition(DDCBrightness.featureReply(reply(max: 100, value: 10, code: 0x12), for: .brightness) == nil)
    precondition(DDCBrightness.featureReply(reply(max: 100, value: 10, status: 1), for: .brightness) == nil)
    precondition(DDCBrightness.featureReply(Array(valid.dropLast()), for: .brightness) == nil)
    var corrupted = valid
    corrupted[9] ^= 1
    precondition(DDCBrightness.featureReply(corrupted, for: .brightness) == nil)

    precondition(DDCBrightness.featurePacket(.contrast, value: 1) == [0x84, 0x03, 0x12, 0, 1, 0xab])
    precondition(DDCBrightness.featureReply(reply(max: 60, value: 12, code: 0x62), for: .volume)?.percent == 20)
    precondition(DDCBrightness.featureReply(reply(max: 0, value: 17, code: 0x60), for: .input)?.current == 17)
    precondition(DDCBrightness.featureReply(reply(max: 0, value: 0, code: 0x60), for: .input) == nil)
    precondition(DDCBrightness.capabilitiesRequest(offset: 256) == [0x83, 0xf3, 1, 0, 0x4e])
    let chunk = capabilityReply("60(11", offset: 256)
    precondition(DDCBrightness.capabilitiesChunk(chunk, offset: 256) == Array("60(11".utf8))
    precondition(DDCBrightness.capabilitiesChunk(chunk, offset: 0) == nil)
    precondition(DDCBrightness.capabilitiesChunk(Array(chunk.dropLast()), offset: 256) == nil)
    precondition(DDCBrightness.capabilitiesChunk(capabilityReply("", offset: 0), offset: 0) == [])
    precondition(DDCBrightness.advertisedInputs(in: "(model(vcpname(60(02)))vcp(101260 (11 0f 1B11)62))") == [17, 15, 27])
    precondition(DDCBrightness.advertisedInputs(in: "(vcp(14(60(11)) 62))").isEmpty)
    precondition(DDCBrightness.advertisedInputs(in: "(vcp(60(1H 11)))").isEmpty)
    precondition(DDCBrightness.advertisedInputs(in: "(vcp(60(11").isEmpty)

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

  private static func capabilityReply(_ text: String, offset: UInt16) -> [UInt8] {
    let bytes = Array(text.utf8)
    let header: [UInt8] = [0x6e, 0x80 | UInt8(bytes.count + 3), 0xe3, UInt8(offset >> 8), UInt8(truncatingIfNeeded: offset)]
    let packet = header + bytes
    return packet + [packet.reduce(0x50, ^)]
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

import CoreGraphics
import Foundation
import IOKit

#if arch(arm64)
@_silgen_name("IOAVServiceCreateWithService")
private func createAVService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?

@_silgen_name("IOAVServiceReadI2C")
private func readI2C(_ service: CFTypeRef, _ address: UInt32, _ offset: UInt32,
                     _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn

@_silgen_name("IOAVServiceWriteI2C")
private func writeI2C(_ service: CFTypeRef, _ address: UInt32, _ offset: UInt32,
                      _ buffer: UnsafeRawPointer, _ size: UInt32) -> IOReturn
#endif

enum DDCBrightness {
  enum Feature: UInt8 {
    case brightness = 0x10
    case contrast = 0x12
    case volume = 0x62
    case input = 0x60
  }

  struct Controls {
    let contrast: Value?
    let volume: Value?
    let input: Value?
    let inputs: [UInt16]
  }

  struct Identity: Equatable {
    let vendor: UInt32
    let model: UInt32
    let serial: UInt32

    init(display: CGDirectDisplayID) {
      vendor = CGDisplayVendorNumber(display)
      model = CGDisplayModelNumber(display)
      serial = CGDisplaySerialNumber(display)
    }

    init?(edid: [UInt8]) {
      guard edid.count == 128, edid.prefix(8).elementsEqual([0, 255, 255, 255, 255, 255, 255, 0]),
            edid.reduce(UInt8(0), &+) == 0 else { return nil }
      vendor = UInt32(edid[8]) << 8 | UInt32(edid[9])
      model = UInt32(edid[11]) << 8 | UInt32(edid[10])
      serial = (12...15).reversed().reduce(0) { ($0 << 8) | UInt32(edid[$1]) }
    }
  }

  struct Value: Equatable {
    let current: UInt16
    let maximum: UInt16

    var percent: Int { maximum == 0 ? 0 : Int((Double(current) * 100 / Double(maximum)).rounded()) }

    func rawValue(at position: Int, minimum: UInt16 = 0) -> UInt16 {
      max(minimum, UInt16((Double(maximum) * Double(min(max(position, 0), 100)) / 100).rounded()))
    }
  }

  struct Endpoint {
    fileprivate let avService: CFTypeRef
    fileprivate let identity: Identity
    var value: Value?

    func controls(for display: CGDirectDisplayID) -> Controls? {
      #if arch(arm64)
      guard isCurrent(display) else { return nil }
      let contrast = DDCBrightness.read(.contrast, from: avService)
      let volume = DDCBrightness.read(.volume, from: avService)
      let input = DDCBrightness.read(.input, from: avService)
      let inputs = input == nil ? [] : DDCBrightness.readInputs(from: avService)
      return Controls(contrast: contrast, volume: volume, input: input, inputs: inputs)
      #else
      return nil
      #endif
    }

    func write(_ rawValue: UInt16, to display: CGDirectDisplayID, feature: Feature = .brightness) -> Bool {
      #if arch(arm64)
      guard isCurrent(display) else { return false }
      let packet = DDCBrightness.featurePacket(feature, value: rawValue)
      return DDCBrightness.send(packet, to: avService, copies: feature == .input ? 1 : 2)
      #else
      return false
      #endif
    }

    #if arch(arm64)
    private func isCurrent(_ display: CGDirectDisplayID) -> Bool {
      CGDisplayIsActive(display) != 0 && CGDisplayIsInMirrorSet(display) == 0 &&
        Identity(display: display) == identity && DDCBrightness.readIdentity(avService) == identity
    }
    #endif
  }

  static func matchingChannel(for display: Int, displays: [Identity], channels: [Identity]) -> Int? {
    let identity = displays[display]
    guard displays.filter({ $0 == identity }).count == 1 else { return nil }
    let matches = channels.indices.filter { channels[$0] == identity }
    return matches.count == 1 ? matches.first : nil
  }

  static func featurePacket(_ feature: Feature, value: UInt16? = nil) -> [UInt8] {
    let payload: [UInt8]
    if let value = value {
      payload = [0x84, 0x03, feature.rawValue, UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]
    } else {
      payload = [0x82, 0x01, feature.rawValue]
    }
    return payload + [payload.reduce(0x6e ^ 0x51, ^)]
  }

  static func featureReply(_ bytes: [UInt8], for feature: Feature) -> Value? {
    guard bytes.count >= 11, bytes.prefix(5).elementsEqual([0x6e, 0x88, 0x02, 0x00, feature.rawValue]),
          bytes.prefix(11).reduce(0x50, ^) == 0 else { return nil }
    let maximum = UInt16(bytes[6]) << 8 | UInt16(bytes[7])
    let current = UInt16(bytes[8]) << 8 | UInt16(bytes[9])
    guard feature == .input ? current != 0 : (maximum > 0 && current <= maximum) else { return nil }
    return Value(current: current, maximum: maximum)
  }

  /// Synchronous I2C operations belong on the caller's serial I/O queue.
  static func discover(targets: Set<CGDirectDisplayID>) -> [CGDirectDisplayID: Endpoint] {
    #if arch(arm64)
    var count: UInt32 = 0
    guard !targets.isEmpty, CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [:] }
    var online = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetOnlineDisplayList(count, &online, &count) == .success else { return [:] }
    let externalDisplays = online.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMasterPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else { return [:] }
    defer { IOObjectRelease(iterator) }

    var channels: [(service: CFTypeRef, identity: Identity)] = []
    while case let service = IOIteratorNext(iterator), service != 0 {
      defer { IOObjectRelease(service) }
      let location = IORegistryEntryCreateCFProperty(service, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
      guard location == "External", let avService = createAVService(kCFAllocatorDefault, service)?.takeRetainedValue(),
            let identity = readIdentity(avService) else { continue }
      channels.append((avService, identity))
    }

    let displayIDs = externalDisplays.map(Identity.init(display:))
    let channelIDs = channels.map(\.identity)
    var endpoints: [CGDirectDisplayID: Endpoint] = [:]
    for (index, display) in externalDisplays.enumerated() where targets.contains(display) {
      guard let match = matchingChannel(for: index, displays: displayIDs, channels: channelIDs) else { continue }
      let channel = channels[match]
      let value = read(.brightness, from: channel.service)
      endpoints[display] = Endpoint(avService: channel.service, identity: channel.identity, value: value)
    }
    return endpoints
    #else
    return [:]
    #endif
  }

  static func capabilitiesRequest(offset: Int) -> [UInt8] {
    let payload: [UInt8] = [0x83, 0xf3, UInt8(offset >> 8), UInt8(truncatingIfNeeded: offset)]
    return payload + [payload.reduce(0x6e ^ 0x51, ^)]
  }

  static func capabilitiesChunk(_ reply: [UInt8], offset: Int) -> [UInt8]? {
    guard reply.count >= 6, reply[0] == 0x6e, reply[1] & 0x80 != 0, reply[2] == 0xe3,
          (Int(reply[3]) << 8 | Int(reply[4])) == offset else { return nil }
    let end = Int(reply[1] & 0x7f) + 2
    guard (5...37).contains(end), reply.count > end, reply.prefix(end + 1).reduce(0x50, ^) == 0 else { return nil }
    return Array(reply[5..<end])
  }

  static func advertisedInputs(in text: String) -> [UInt16] {
    guard let marker = text.range(of: #"(?i)(?<![a-z0-9])vcp\s*\("#, options: .regularExpression) else { return [] }
    var depth = 1
    var code = ""
    var startsToken = false
    var inputList: String?
    for character in text[marker.upperBound...] {
      if character == "(" {
        if depth == 1, code.suffix(2) == "60", code.allSatisfy(\.isHexDigit) {
          inputList = ""
        } else if inputList != nil { return [] }
        depth += 1
      } else if character == ")" {
        if let inputList = inputList {
          var seen = Set<UInt16>()
          var inputs: [UInt16] = []
          for word in inputList.split(whereSeparator: \.isWhitespace) {
            guard word.count.isMultiple(of: 2) else { return [] }
            let digits = Array(word)
            for index in stride(from: 0, to: digits.count, by: 2) {
              guard let value = UInt16(String(digits[index...index + 1]), radix: 16) else { return [] }
              if value != 0, seen.insert(value).inserted { inputs.append(value) }
            }
          }
          return inputs
        }
        depth -= 1
        if depth == 0 { return [] }
        code = ""
        startsToken = false
      } else if inputList != nil {
        inputList?.append(character)
      } else if depth == 1 {
        if character.isWhitespace {
          startsToken = true
        } else {
          if startsToken { code = "" }
          startsToken = false
          code.append(character)
        }
      }
    }
    return []
  }

  #if arch(arm64)
  private static func read(_ feature: Feature, from service: CFTypeRef) -> Value? {
    guard send(featurePacket(feature), to: service) else { return nil }
    Thread.sleep(forTimeInterval: 0.06)
    var reply = [UInt8](repeating: 0, count: 12)
    guard readI2C(service, 0x37, 0x51, &reply, UInt32(reply.count)) == kIOReturnSuccess else { return nil }
    return featureReply(reply, for: feature)
  }

  private static func readInputs(from service: CFTypeRef) -> [UInt16] {
    var bytes: [UInt8] = []
    // Stop on the first invalid response and bound discovery on monitors with broken firmware.
    for _ in 0..<64 {
      guard send(capabilitiesRequest(offset: bytes.count), to: service, copies: 1) else { break }
      Thread.sleep(forTimeInterval: 0.06)
      var reply = [UInt8](repeating: 0, count: 38)
      guard readI2C(service, 0x37, 0x51, &reply, UInt32(reply.count)) == kIOReturnSuccess,
            let chunk = capabilitiesChunk(reply, offset: bytes.count), !chunk.isEmpty else { break }
      bytes += chunk
      // The feature list can be used as soon as its input entry is complete.
      let inputs = advertisedInputs(in: String(decoding: bytes, as: UTF8.self))
      if !inputs.isEmpty { return inputs }
      if chunk.contains(0) { break }
    }
    return []
  }

  private static func readIdentity(_ service: CFTypeRef) -> Identity? {
    var edid = [UInt8](repeating: 0, count: 128)
    guard readI2C(service, 0x50, 0, &edid, UInt32(edid.count)) == kIOReturnSuccess else { return nil }
    return Identity(edid: edid)
  }

  private static func send(_ packet: [UInt8], to service: CFTypeRef, copies: Int = 2) -> Bool {
    for _ in 0..<copies {
      Thread.sleep(forTimeInterval: 0.01)
      guard writeI2C(service, 0x37, 0x51, packet, UInt32(packet.count)) == kIOReturnSuccess else { return false }
    }
    return true
  }
  #endif
}

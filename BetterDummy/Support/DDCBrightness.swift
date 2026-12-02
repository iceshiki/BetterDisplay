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

    var percent: Int { Int((Double(current) * 100 / Double(maximum)).rounded()) }

    func rawValue(at position: Int) -> UInt16 {
      // Keep one nonzero hardware step beneath the software range.
      max(1, UInt16((Double(maximum) * Double(min(max(position, 0), 100)) / 100).rounded()))
    }
  }

  struct Endpoint {
    fileprivate let avService: CFTypeRef
    fileprivate let identity: Identity
    var value: Value

    func write(_ rawValue: UInt16, to display: CGDirectDisplayID) -> Bool {
      #if arch(arm64)
      guard CGDisplayIsActive(display) != 0, CGDisplayIsInMirrorSet(display) == 0,
            Identity(display: display) == identity,
            DDCBrightness.readIdentity(avService) == identity else { return false }
      return DDCBrightness.send(DDCBrightness.brightnessPacket(value: rawValue), to: avService)
      #else
      return false
      #endif
    }
  }

  static func matchingChannel(for display: Int, displays: [Identity], channels: [Identity]) -> Int? {
    let identity = displays[display]
    guard displays.filter({ $0 == identity }).count == 1 else { return nil }
    let matches = channels.indices.filter { channels[$0] == identity }
    return matches.count == 1 ? matches.first : nil
  }

  static func brightnessPacket(value: UInt16? = nil) -> [UInt8] {
    let payload: [UInt8]
    if let value = value {
      payload = [0x84, 0x03, 0x10, UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]
    } else {
      payload = [0x82, 0x01, 0x10]
    }
    return payload + [payload.reduce(0x6e ^ 0x51, ^)]
  }

  static func brightnessReply(_ bytes: [UInt8]) -> Value? {
    guard bytes.count >= 11, bytes.prefix(5).elementsEqual([0x6e, 0x88, 0x02, 0x00, 0x10]),
          bytes.prefix(11).reduce(0x50, ^) == 0 else { return nil }
    let maximum = UInt16(bytes[6]) << 8 | UInt16(bytes[7])
    let current = UInt16(bytes[8]) << 8 | UInt16(bytes[9])
    guard maximum > 0, current <= maximum else { return nil }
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
      guard send(brightnessPacket(), to: channel.service) else { continue }
      Thread.sleep(forTimeInterval: 0.06)
      var reply = [UInt8](repeating: 0, count: 12)
      guard readI2C(channel.service, 0x37, 0x51, &reply, UInt32(reply.count)) == kIOReturnSuccess,
            let value = brightnessReply(reply) else { continue }
      endpoints[display] = Endpoint(avService: channel.service, identity: channel.identity, value: value)
    }
    return endpoints
    #else
    return [:]
    #endif
  }

  #if arch(arm64)
  private static func readIdentity(_ service: CFTypeRef) -> Identity? {
    var edid = [UInt8](repeating: 0, count: 128)
    guard readI2C(service, 0x50, 0, &edid, UInt32(edid.count)) == kIOReturnSuccess else { return nil }
    return Identity(edid: edid)
  }

  private static func send(_ packet: [UInt8], to service: CFTypeRef) -> Bool {
    for _ in 0..<2 {
      Thread.sleep(forTimeInterval: 0.01)
      guard writeI2C(service, 0x37, 0x51, packet, UInt32(packet.count)) == kIOReturnSuccess else { return false }
    }
    return true
  }
  #endif
}

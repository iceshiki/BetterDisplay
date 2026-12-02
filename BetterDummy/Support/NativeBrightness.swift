import CoreGraphics
import Darwin

enum NativeBrightness {
  // Use the first standard keyboard step as the handoff to software dimming.
  static let floor = 0.0625
  static let hardwareSpan = 94

  private typealias Read = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
  private typealias Write = @convention(c) (CGDirectDisplayID, Float) -> Int32
  private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool

  // Keep the optional system framework loaded for the lifetime of its function pointers.
  private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY | RTLD_LOCAL)
  private static let read: Read? = symbol("DisplayServicesGetBrightness", as: Read.self)
  private static let write: Write? = symbol("DisplayServicesSetBrightness", as: Write.self)
  private static let canChange: CanChange? = symbol("DisplayServicesCanChangeBrightness", as: CanChange.self)

  private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
    guard let library = library, let address = dlsym(library, name) else { return nil }
    return unsafeBitCast(address, to: type)
  }

  static func value(for display: CGDirectDisplayID) -> Double? {
    guard let read = read, write != nil, canChange?(display) == true else { return nil }
    var value: Float = 0
    guard read(display, &value) == 0, value.isFinite, (0...1).contains(value) else { return nil }
    return Double(value)
  }

  static func set(_ value: Double, for display: CGDirectDisplayID) -> Bool {
    write?(display, Float(value)) == 0
  }

  static func brightness(for position: Int) -> Double {
    min(1, floor + Double(max(0, position)) / 100)
  }

  static func position(for brightness: Double) -> Int {
    max(0, min(hardwareSpan, Int(((brightness - floor) * 100).rounded())))
  }
}

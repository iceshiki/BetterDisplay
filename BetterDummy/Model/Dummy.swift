//
//  BetterDummy
//
//  Created by @waydabber
//

import Cocoa
import Foundation
import os.log

class Dummy: Equatable {
  var virtualDisplay: CGVirtualDisplay?
  var dummyDefinition: DummyDefinition
  let customConfiguration: CustomDummyConfiguration?
  let serialNum: UInt32
  var isConnected: Bool = false
  var isSleepDisconnected: Bool = false
  var associatedDisplayPrefsId: String = ""
  var associatedDisplayName: String = ""
  var displayIdentifier: CGDirectDisplayID = 0 // This contains valid info only if the display is connected

  static func == (lhs: Dummy, rhs: Dummy) -> Bool {
    lhs.serialNum == rhs.serialNum
  }

  init(dummyDefinition: DummyDefinition, serialNum: UInt32 = 0, doConnect: Bool = true, customConfiguration: CustomDummyConfiguration? = nil) {
    var storedSerialNum: UInt32 = serialNum
    if storedSerialNum == 0 {
      storedSerialNum = UInt32.random(in: 1 ... UInt32.max)
    }
    self.dummyDefinition = dummyDefinition
    self.serialNum = storedSerialNum
    self.customConfiguration = customConfiguration
    if doConnect {
      _ = self.connect()
    }
  }

  func getName() -> String {
    "Dummy \(customConfiguration?.name ?? self.dummyDefinition.description.components(separatedBy: " ").first ?? self.dummyDefinition.description)"
  }

  func getMenuItemTitle() -> String {
    "\(self.dummyDefinition.description.components(separatedBy: " ").first ?? "") - #\(String(format: "%02X", self.serialNum))"
  }

  func getSerialNumber() -> String {
    "\(String(format: "%02X", self.serialNum))"
  }

  func connect(sleepConnect: Bool = false) -> Bool {
    guard sleepConnect && self.isSleepDisconnected || !sleepConnect else {
      return false
    }
    self.isSleepDisconnected = false
    if self.virtualDisplay != nil || self.isConnected {
      os_log("Attempted to connect the already connected display %{public}@. Interpreting as connect cycle.", type: .info, "\(self.getName())")
      self.disconnect()
    }
    let name: String = self.getName()
    let display: CGVirtualDisplay?
    if let customConfiguration = customConfiguration {
      display = Self.createCustomDisplay(customConfiguration, name: name, serial: serialNum)
    } else {
      display = Self.createVirtualDisplay(dummyDefinition, name: name, serialNum: serialNum)
    }
    if let virtualDisplay = display {
      self.virtualDisplay = virtualDisplay
      self.displayIdentifier = virtualDisplay.displayID
      self.isConnected = true
      os_log("Display %{public}@ successfully connected", type: .info, "\(name)")
      return true
    } else {
      os_log("Failed to connect display %{public}@", type: .info, "\(name)")
      return false
    }
  }

  func selectInitialCustomMode(retries: Int = 5) {
    guard let config = customConfiguration, config.hiDPI, isConnected else { return }
    if let display = DisplayManager.getDisplayById(displayIdentifier) {
      display.updateResolutions()
      if let resolution = display.resolutions.first(where: {
        $0.value.hiDPI && $0.value.width == config.width / 2 && $0.value.height == config.height / 2
      }) {
        if !resolution.value.isActive {
          display.changeResolution(resolutionItemNumber: Int32(resolution.key))
          app.menu.populateAppMenu()
        }
        return
      }
    }
    guard retries > 0 else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
      self?.selectInitialCustomMode(retries: retries - 1)
    }
  }

  func associateDisplay(display: Display) {
    self.associatedDisplayPrefsId = display.prefsId
    self.associatedDisplayName = display.name
  }

  func disassociateDisplay() {
    self.associatedDisplayPrefsId = ""
    self.associatedDisplayName = ""
  }

  func hasAssociatedDisplay() -> Bool {
    self.associatedDisplayPrefsId == "" ? false : true
  }

  func disconnect(sleepDisconnect: Bool = false) {
    self.virtualDisplay = nil
    self.isConnected = false
    self.isSleepDisconnected = sleepDisconnect
    os_log("Disconnected virtual display: %{public}@", type: .info, "\(self.getName())")
  }

  private static func createCustomDisplay(_ config: CustomDummyConfiguration, name: String, serial: UInt32) -> CGVirtualDisplay? {
    guard config.isAllowed, let descriptor = CGVirtualDisplayDescriptor() else { return nil }
    descriptor.name = name
    descriptor.vendorID = 0xF0F0
    descriptor.productID = 0x8000 | (serial >> 16)
    descriptor.serialNum = serial
    descriptor.maxPixelsWide = UInt32(config.width)
    descriptor.maxPixelsHigh = UInt32(config.height)
    descriptor.sizeInMillimeters = CGSize(width: Double(config.width) * 25.4 / 110,
                                          height: Double(config.height) * 25.4 / 110)
    guard let display = CGVirtualDisplay(descriptor: descriptor), let settings = CGVirtualDisplaySettings(),
          let native = CGVirtualDisplayMode(width: UInt32(config.width),
                                            height: UInt32(config.height), refreshRate: config.refreshRate) else { return nil }
    settings.hiDPI = config.hiDPI ? 1 : 0
    if config.hiDPI {
      guard let scaled = CGVirtualDisplayMode(width: UInt32(config.width / 2),
                                             height: UInt32(config.height / 2), refreshRate: config.refreshRate) else { return nil }
      settings.modes = [scaled, native]
    } else {
      settings.modes = [native]
    }
    guard display.applySettings(settings), display.displayID != 0 else { return nil }
    return display
  }

  static func createVirtualDisplay(_ definition: DummyDefinition, name: String, serialNum: UInt32, hiDPI: Bool = true) -> CGVirtualDisplay? {
    os_log("Creating virtual display: %{public}@", type: .info, "\(name)")
    if let descriptor = CGVirtualDisplayDescriptor() {
      os_log("- Preparing descriptor...", type: .info)
      descriptor.queue = DispatchQueue.global(qos: .userInteractive)
      descriptor.name = name
      descriptor.whitePoint = CGPoint(x: 0.950, y: 1.000) // "Taken from Generic RGB Profile.icc"
      descriptor.redPrimary = CGPoint(x: 0.454, y: 0.242) // "Taken from Generic RGB Profile.icc"
      descriptor.greenPrimary = CGPoint(x: 0.353, y: 0.674) // "Taken from Generic RGB Profile.icc"
      descriptor.bluePrimary = CGPoint(x: 0.157, y: 0.084) // "Taken from Generic RGB Profile.icc"
      descriptor.maxPixelsWide = UInt32(definition.aspectWidth * definition.multiplierStep * definition.maxMultiplier)
      descriptor.maxPixelsHigh = UInt32(definition.aspectHeight * definition.multiplierStep * definition.maxMultiplier)
      // Dummy will be fixed at 24" for now
      let diagonalSizeRatio: Double = (24 * 25.4) / sqrt(Double(definition.aspectWidth * definition.aspectWidth + definition.aspectHeight * definition.aspectHeight))
      descriptor.sizeInMillimeters = CGSize(width: Double(definition.aspectWidth) * diagonalSizeRatio, height: Double(definition.aspectHeight) * diagonalSizeRatio)
      descriptor.serialNum = serialNum
      descriptor.productID = UInt32(min(definition.aspectWidth - 1, 255) * 256 + min(definition.aspectHeight - 1, 255))
      descriptor.vendorID = UInt32(0xF0F0)
      if let display = CGVirtualDisplay(descriptor: descriptor) {
        os_log("- Creating display, preparing modes...", type: .info)
        var modes = [CGVirtualDisplayMode?](repeating: nil, count: definition.maxMultiplier - definition.minMultiplier + 1)
        for multiplier in definition.minMultiplier ... definition.maxMultiplier {
          for refreshRate in definition.refreshRates {
            let width = UInt32(definition.aspectWidth * multiplier * definition.multiplierStep)
            let height = UInt32(definition.aspectHeight * multiplier * definition.multiplierStep)
            modes[multiplier - definition.minMultiplier] = CGVirtualDisplayMode(width: width, height: height, refreshRate: refreshRate)!
          }
        }
        if let settings = CGVirtualDisplaySettings() {
          os_log("- Preparing settings for display...", type: .info)
          settings.hiDPI = hiDPI ? 1 : 0
          settings.modes = modes as [Any]
          if display.applySettings(settings) {
            os_log("- Settings are successfully applied. Dummy Display ID is %{public}@", type: .info, String(display.displayID))
            return display
          }
        }
      }
    }
    return nil
  }
}

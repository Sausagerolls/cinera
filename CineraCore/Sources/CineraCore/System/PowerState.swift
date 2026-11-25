import Foundation
#if canImport(UIKit)
import UIKit
#else
import IOKit.ps
#endif

/// Whether the device is on mains power (for overnight Smart Sync).
@MainActor
public enum PowerState {
    public static var isCharging: Bool {
        #if canImport(UIKit)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let s = UIDevice.current.batteryState
        return s == .charging || s == .full
        #else
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return true }
        return type == kIOPSACPowerValue
        #endif
    }
}

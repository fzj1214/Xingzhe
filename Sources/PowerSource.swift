import Foundation
import IOKit.ps

/// 电源状态：是否在用电池，以及内置电池的电量百分比（台式机没有电池时为 nil）。
struct PowerStatus: Equatable {
    var onBattery: Bool
    var level: Int?
}

/// 监听电源变化（插拔电源、电量变化），在主线程回调。
final class PowerSourceMonitor {
    private var source: CFRunLoopSource?
    private let onChange: (PowerStatus) -> Void

    init(onChange: @escaping (PowerStatus) -> Void) {
        self.onChange = onChange
    }

    func start() {
        guard source == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<PowerSourceMonitor>.fromOpaque(context).takeUnretainedValue()
            monitor.onChange(PowerSourceMonitor.current())
        }
        guard let runLoopSource = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else {
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        source = runLoopSource
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
        source = nil
    }

    deinit { stop() }

    static func current() -> PowerStatus {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return PowerStatus(onBattery: false, level: nil)
        }
        let providing = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        var level: Int?
        if let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for item in list {
                guard let description = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                      description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                      let current = description[kIOPSCurrentCapacityKey] as? Int,
                      let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0
                else { continue }
                level = Int((Double(current) / Double(maximum) * 100).rounded())
            }
        }
        return PowerStatus(onBattery: providing == kIOPSBatteryPowerValue, level: level)
    }
}

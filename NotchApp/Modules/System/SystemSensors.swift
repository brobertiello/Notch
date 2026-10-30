import Foundation
import IOKit
import IOKit.ps

/// Temperatures from the SoC's sensors. macOS has no public API for these on Apple Silicon, so
/// they're read through the HID event system's (undocumented) client, looked up at runtime:
/// if a macOS update removes it, the temperatures just disappear. Read-only.
final class TemperatureSensors {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias CopyEventFn = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias FloatValueFn = @convention(c) (AnyObject, Int32) -> Double

    private let client: AnyObject?
    private let copyServices: CopyServicesFn?
    private let copyProperty: CopyPropertyFn?
    private let copyEvent: CopyEventFn?
    private let floatValue: FloatValueFn?

    private static let temperatureEvent: Int64 = 15

    init() {
        let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
        func symbol<T>(_ name: String) -> T? { dlsym(handle, name).map { unsafeBitCast($0, to: T.self) } }
        let create: CreateFn? = symbol("IOHIDEventSystemClientCreate")
        let setMatching: SetMatchingFn? = symbol("IOHIDEventSystemClientSetMatching")
        copyServices = symbol("IOHIDEventSystemClientCopyServices")
        copyProperty = symbol("IOHIDServiceClientCopyProperty")
        copyEvent = symbol("IOHIDServiceClientCopyEvent")
        floatValue = symbol("IOHIDEventGetFloatValue")
        let client = create?(kCFAllocatorDefault)?.takeRetainedValue()
        if let client, let setMatching {
            // Apple-vendor temperature sensors.
            _ = setMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        }
        self.client = client
    }

    /// Sensor name → °C.
    func read() -> [(name: String, celsius: Double)] {
        guard let client, let copyServices, let copyProperty, let copyEvent, let floatValue,
              let services = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return [] }
        return services.compactMap { service in
            guard let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String,
                  let event = copyEvent(service, Self.temperatureEvent, 0, 0)?.takeRetainedValue() else { return nil }
            return (name, floatValue(event, Int32(Self.temperatureEvent << 16)))
        }
    }
}

/// What the readings mean for each tile. Pure — tested.
enum TemperatureGroups {
    struct Result: Equatable {
        var cpu: Double?
        var gpu: Double?
        var ssd: Double?
        var battery: Double?
    }

    static func group(_ readings: [(name: String, celsius: Double)]) -> Result {
        // Sensors that aren't wired up report nonsense (−22 °C, 0, 200+).
        let valid = readings.filter { $0.celsius > 5 && $0.celsius < 130 }
        func hottest(_ match: (String) -> Bool) -> Double? { valid.filter { match($0.name) }.map(\.celsius).max() }
        func average(_ match: (String) -> Bool) -> Double? {
            let values = valid.filter { match($0.name) }.map(\.celsius)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        let lower = { (name: String) in name.lowercased() }
        return Result(
            cpu: hottest { lower($0).contains("tdie") || lower($0).contains("cpu") || lower($0).contains("pacc") || lower($0).contains("eacc") },
            gpu: hottest { lower($0).contains("gpu") },
            ssd: hottest { lower($0).contains("nand") || lower($0).contains("ssd") },
            battery: average { lower($0).contains("battery") }
        )
    }
}

/// GPU utilization and disk I/O counters from the IOKit registry (public, read-only).
enum IORegistryStats {
    /// The GPU's "Device Utilization %", 0…100.
    static func gpuUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var result: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
                  let value = stats["Device Utilization %"] as? NSNumber else { continue }
            result = max(result ?? 0, value.doubleValue)
        }
        return result
    }

    /// Total bytes read and written by every disk since boot.
    static func diskBytes() -> (read: UInt64, written: UInt64) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else { return (0, 0) }
        defer { IOObjectRelease(iterator) }
        var read: UInt64 = 0, written: UInt64 = 0
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] else { continue }
            read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            written += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return (read, written)
    }
}

/// The battery: charge, state, time left, health and temperature.
struct BatteryReading: Equatable {
    var percent: Double
    var isCharging: Bool
    var onBattery: Bool
    /// Minutes, while known.
    var minutesLeft: Int?
    /// Full-charge capacity as a share of the design capacity, 0…100.
    var health: Double?
    var cycleCount: Int?

    static func read() -> BatteryReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            let charging = description[kIOPSIsChargingKey] as? Bool ?? false
            let onBattery = description[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
            let minutes = (charging ? description[kIOPSTimeToFullChargeKey] : description[kIOPSTimeToEmptyKey]) as? Int
            var reading = BatteryReading(percent: Double(current) / Double(maximum) * 100, isCharging: charging, onBattery: onBattery,
                                         minutesLeft: minutes.flatMap { $0 > 0 ? $0 : nil })
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if service != 0 {
                defer { IOObjectRelease(service) }
                func number(_ key: String) -> Double? {
                    (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.doubleValue
                }
                if let full = number("AppleRawMaxCapacity"), let design = number("DesignCapacity"), design > 0 {
                    reading.health = min(100, full / design * 100)
                }
                reading.cycleCount = number("CycleCount").map(Int.init)
            }
            return reading
        }
        return nil
    }
}

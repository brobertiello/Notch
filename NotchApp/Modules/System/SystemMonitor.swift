import AppKit
import Darwin
import Foundation
import Observation

/// One process at one moment: total CPU time (ns), resident memory and disk bytes so far.
struct ProcessSample: Equatable, Sendable {
    let pid: Int32
    let name: String
    let cpuNanoseconds: UInt64
    let residentBytes: UInt64
    let diskBytes: UInt64
}

/// A row of Top processes.
struct ProcessUsage: Identifiable, Equatable, Sendable {
    var id: Int32 { pid }
    let pid: Int32
    var name: String
    /// Percent of one core (Activity Monitor style: 200% = two cores busy).
    let cpuPercent: Double
    let residentBytes: UInt64
    /// Bytes per second.
    let diskRate: Double
}

enum ProcessSort: String, CaseIterable, Sendable {
    case cpu, memory, disk

    var label: String {
        switch self {
        case .cpu: "CPU"
        case .memory: "Memory"
        case .disk: "Disk"
        }
    }

    /// For the sort control, where three full names don't fit.
    var shortLabel: String { self == .memory ? "Mem" : label }
}

/// The arithmetic behind the System page. Pure — tested.
enum SystemMath {
    struct CPUTicks: Equatable, Sendable {
        var user: UInt64
        var system: UInt64
        var idle: UInt64
        var nice: UInt64
        var total: UInt64 { user + system + idle + nice }
    }

    /// Busy share between two readings, 0…100, split into user and system.
    static func cpuUsage(from old: CPUTicks, to new: CPUTicks) -> (user: Double, system: Double) {
        let total = Double(new.total &- old.total)
        guard total > 0 else { return (0, 0) }
        let user = Double((new.user &- old.user) &+ (new.nice &- old.nice)) / total * 100
        let system = Double(new.system &- old.system) / total * 100
        return (min(user, 100), min(system, 100))
    }

    /// Per second; a counter that went backwards (reset, wrap) reads as zero.
    static func rate(from old: UInt64, to new: UInt64, seconds: Double) -> Double {
        guard seconds > 0, new >= old else { return 0 }
        return Double(new - old) / seconds
    }

    static func topProcesses(previous: [Int32: ProcessSample], current: [ProcessSample], seconds: Double,
                             sort: ProcessSort, limit: Int) -> [ProcessUsage] {
        let usages = current.map { sample -> ProcessUsage in
            let old = previous[sample.pid]
            let cpu = old.map { seconds > 0 && sample.cpuNanoseconds >= $0.cpuNanoseconds
                ? Double(sample.cpuNanoseconds - $0.cpuNanoseconds) / (seconds * 1e9) * 100 : 0 } ?? 0
            let disk = old.map { rate(from: $0.diskBytes, to: sample.diskBytes, seconds: seconds) } ?? 0
            return ProcessUsage(pid: sample.pid, name: sample.name, cpuPercent: cpu, residentBytes: sample.residentBytes, diskRate: disk)
        }
        let sorted: [ProcessUsage] = switch sort {
        case .cpu: usages.sorted { $0.cpuPercent == $1.cpuPercent ? $0.residentBytes > $1.residentBytes : $0.cpuPercent > $1.cpuPercent }
        case .memory: usages.sorted { $0.residentBytes > $1.residentBytes }
        case .disk: usages.sorted { $0.diskRate == $1.diskRate ? $0.cpuPercent > $1.cpuPercent : $0.diskRate > $1.diskRate }
        }
        return Array(sorted.prefix(limit))
    }

    /// "2.1 MB/s", "140 KB/s", "0 KB/s".
    static func bytesPerSecond(_ value: Double) -> String {
        let units = ["KB/s", "MB/s", "GB/s"]
        var amount = value / 1000
        var index = 0
        while amount >= 1000, index < units.count - 1 {
            amount /= 1000
            index += 1
        }
        return amount < 10 && index > 0 ? String(format: "%.1f %@", amount, units[index]) : "\(Int(amount.rounded())) \(units[index])"
    }

    /// Where a tile's chart draws its samples: spread over the full width however few there
    /// are (one sample is a level line), `top` at the top, 1 pt clear of both edges.
    static func graphPoints(_ values: [Double], width: CGFloat, height: CGFloat, top: Double) -> [CGPoint] {
        func y(_ value: Double) -> CGFloat { height - 1 - CGFloat(min(max(value / top, 0), 1)) * (height - 2) }
        guard values.count > 1 else { return values.first.map { [CGPoint(x: 0, y: y($0)), CGPoint(x: width, y: y($0))] } ?? [] }
        let step = width / CGFloat(values.count - 1)
        return values.enumerated().map { CGPoint(x: CGFloat($0.offset) * step, y: y($0.element)) }
    }

    /// The outline of the shading under a chart's line: down to the baseline at both ends.
    static func graphArea(under points: [CGPoint], height: CGFloat) -> [CGPoint] {
        guard let first = points.first, let last = points.last else { return [] }
        return [CGPoint(x: first.x, y: height)] + points + [CGPoint(x: last.x, y: height)]
    }

    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(min(value, UInt64(Int64.max))), countStyle: .memory)
    }

    /// The latest `count` values, oldest first.
    static func appending(_ value: Double, to history: [Double], count: Int) -> [Double] {
        Array((history + [value]).suffix(count))
    }
}

/// The Mac's performance, sampled once a second while the System page is on screen (and not at
/// all otherwise — the module itself does no work). Keeps a minute of history per metric.
@MainActor
@Observable
final class SystemMonitor {
    struct Snapshot: Equatable {
        var cpuUser = 0.0
        var cpuSystem = 0.0
        var loadAverage = 0.0
        var cores = ProcessInfo.processInfo.activeProcessorCount
        var memoryUsed: UInt64 = 0
        var memoryTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
        var swapUsed: UInt64 = 0
        /// 1 normal, 2 warning, 4 critical.
        var memoryPressure = 1
        var gpu: Double?
        var networkDown = 0.0
        var networkUp = 0.0
        var diskRead = 0.0
        var diskWrite = 0.0
        var diskFree: Int64?
        var diskTotal: Int64?
        var battery: BatteryReading?
        var temperatures = TemperatureGroups.Result()
        var cpuTotal: Double { cpuUser + cpuSystem }
    }

    private(set) var snapshot = Snapshot()
    private(set) var history: [String: [Double]] = [:]
    private(set) var processes: [ProcessUsage] = []
    /// Notch's own CPU (percent of a core) and memory.
    private(set) var ownCPU = 0.0
    private(set) var ownMemory: UInt64 = 0
    var sort = ProcessSort.cpu {
        didSet { if oldValue != sort { rankProcesses() } }
    }

    static let historyLength = 60
    static let processLimit = 7
    private static let interval: Duration = .seconds(1)

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var lastTicks: SystemMath.CPUTicks?
    @ObservationIgnored private var lastNetwork: (down: UInt64, up: UInt64)?
    @ObservationIgnored private var lastDisk: (read: UInt64, written: UInt64)?
    @ObservationIgnored private var lastProcesses: [Int32: ProcessSample] = [:]
    @ObservationIgnored private var currentProcesses: [ProcessSample] = []
    @ObservationIgnored private var lastSampleAt: Date?
    @ObservationIgnored private var elapsed = 0.0
    @ObservationIgnored private let sensors = TemperatureSensors()
    @ObservationIgnored private let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    /// The System page appeared.
    func beginSampling() {
        viewers += 1
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    /// The page went away (or the module was turned off): sampling stops.
    func endSampling() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        stop()
    }

    func stop() {
        viewers = 0
        task?.cancel()
        task = nil
        lastSampleAt = nil
    }

    private func sample() {
        let now = Date()
        let seconds = lastSampleAt.map { now.timeIntervalSince($0) } ?? 0
        lastSampleAt = now
        var next = snapshot

        if let ticks = Self.cpuTicks() {
            if let lastTicks { (next.cpuUser, next.cpuSystem) = SystemMath.cpuUsage(from: lastTicks, to: ticks) }
            lastTicks = ticks
        }
        var load = [0.0, 0, 0]
        if getloadavg(&load, 3) > 0 { next.loadAverage = load[0] }
        next.memoryUsed = Self.memoryUsed()
        next.swapUsed = Self.swapUsed()
        next.memoryPressure = Self.memoryPressure()
        next.gpu = IORegistryStats.gpuUtilization()

        let network = Self.networkBytes()
        if let lastNetwork, seconds > 0 {
            next.networkDown = SystemMath.rate(from: lastNetwork.down, to: network.down, seconds: seconds)
            next.networkUp = SystemMath.rate(from: lastNetwork.up, to: network.up, seconds: seconds)
        }
        lastNetwork = network
        let disk = IORegistryStats.diskBytes()
        if let lastDisk, seconds > 0 {
            next.diskRead = SystemMath.rate(from: lastDisk.read, to: disk.read, seconds: seconds)
            next.diskWrite = SystemMath.rate(from: lastDisk.written, to: disk.written, seconds: seconds)
        }
        lastDisk = disk
        if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            next.diskFree = values.volumeAvailableCapacityForImportantUsage
            next.diskTotal = values.volumeTotalCapacity.map(Int64.init)
        }
        next.battery = BatteryReading.read()
        next.temperatures = TemperatureGroups.group(sensors.read())
        if let batteryTemperature = next.temperatures.battery { next.temperatures.battery = batteryTemperature }
        snapshot = next

        func push(_ key: String, _ value: Double) {
            history[key] = SystemMath.appending(value, to: history[key] ?? [], count: Self.historyLength)
        }
        push("cpu", next.cpuTotal)
        push("memory", Double(next.memoryUsed) / Double(max(next.memoryTotal, 1)) * 100)
        push("gpu", next.gpu ?? 0)
        push("down", next.networkDown)
        push("up", next.networkUp)
        push("read", next.diskRead)
        push("write", next.diskWrite)
        push("battery", next.battery?.percent ?? 0)

        currentProcesses = Self.processSamples(timebase: timebase)
        elapsed = seconds
        rankProcesses()
        lastProcesses = Dictionary(currentProcesses.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func rankProcesses() {
        guard !currentProcesses.isEmpty else { return }
        let own = getpid()
        let all = SystemMath.topProcesses(previous: lastProcesses, current: currentProcesses, seconds: elapsed,
                                          sort: sort, limit: currentProcesses.count)
        if let me = all.first(where: { $0.pid == own }) {
            ownCPU = me.cpuPercent
            ownMemory = me.residentBytes
        }
        processes = all.prefix(Self.processLimit).map { usage in
            var named = usage
            // Apps by their real name ("Safari" rather than the 16-character process name).
            if let app = NSRunningApplication(processIdentifier: usage.pid), let name = app.localizedName { named.name = name }
            return named
        }
    }

    // MARK: Readings

    private static func cpuTicks() -> SystemMath.CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return .init(user: UInt64(ticks.0), system: UInt64(ticks.1), idle: UInt64(ticks.2), nice: UInt64(ticks.3))
    }

    /// App memory + wired + compressed, as Activity Monitor counts "Memory Used".
    private static func memoryUsed() -> UInt64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let page = UInt64(getpagesize())
        let app = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
        return (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    private static func swapUsed() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? usage.xsu_used : 0
    }

    private static func memoryPressure() -> Int {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? Int(level) : 1
    }

    /// Bytes in and out of the physical interfaces (64-bit counters from the routing sysctl).
    private static func networkBytes() -> (down: UInt64, up: UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return (0, 0) }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return (0, 0) }
        var down: UInt64 = 0, up: UInt64 = 0
        var offset = 0
        buffer.withUnsafeBytes { raw in
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.load(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2 {
                    let message = raw.load(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil {
                        let interface = String(cString: name)
                        if interface.hasPrefix("en") {
                            down += message.ifm_data.ifi_ibytes
                            up += message.ifm_data.ifi_obytes
                        }
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (down, up)
    }

    static func processSamples(timebase: Double) -> [ProcessSample] {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(capacity) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard count > 0 else { return [] }
        var samples: [ProcessSample] = []
        samples.reserveCapacity(Int(count))
        for pid in pids.prefix(Int(count)) where pid > 0 {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            // Other users' processes refuse (no privileges); they're left out.
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            var nameBuffer = [CChar](repeating: 0, count: 64)
            proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            var usage = rusage_info_v2()
            let disk: UInt64 = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) == 0 ? pointer.pointee.ri_diskio_bytesread + pointer.pointee.ri_diskio_byteswritten : 0
                }
            }
            let cpu = UInt64(Double(info.pti_total_user + info.pti_total_system) * timebase)
            samples.append(ProcessSample(pid: pid, name: String(cString: nameBuffer), cpuNanoseconds: cpu,
                                         residentBytes: info.pti_resident_size, diskBytes: disk))
        }
        return samples
    }
}

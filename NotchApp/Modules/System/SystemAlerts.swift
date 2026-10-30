import AppKit
import IOBluetooth
import IOKit.ps
import Observation

/// Battery transitions worth a notice. Pure — tested.
enum BatteryAlerts {
    enum Event: Equatable { case pluggedIn, low(Int) }
    static let thresholds = [20, 10]

    /// What changed between two readings. `warned` holds the thresholds already announced this
    /// discharge; plugging in clears it.
    static func evaluate(previous: BatteryReading?, current: BatteryReading, warned: Set<Int>) -> (events: [Event], warned: Set<Int>) {
        guard current.onBattery else {
            let pluggedIn = previous?.onBattery == true
            return (pluggedIn ? [.pluggedIn] : [], [])
        }
        var warned = warned
        // Only the lowest threshold crossed is announced (waking at 8 % skips the 20 % one).
        let crossed = thresholds.filter { current.percent <= Double($0) && !warned.contains($0) }
        warned.formUnion(thresholds.filter { current.percent <= Double($0) })
        return (crossed.min().map { [.low($0)] } ?? [], warned)
    }
}

/// Spots a process that keeps a core busy. Pure — tested.
enum HogDetector {
    /// Percent of one core that counts as busy.
    static let threshold = 90.0
    /// Consecutive busy checks before it's reported (two checks 30 s apart ≈ a minute).
    static let streakToReport = 2

    static func streaks(previous: [Int32: Int], usages: [ProcessUsage]) -> [Int32: Int] {
        var next: [Int32: Int] = [:]
        for usage in usages where usage.cpuPercent >= threshold {
            next[usage.pid] = (previous[usage.pid] ?? 0) + 1
        }
        return next
    }
}

/// Headphone notices' text. Pure — tested.
enum HeadphoneText {
    /// "L 80% · R 78%", "80%", or nil when the device reports no battery.
    static func battery(left: Int?, right: Int?, single: Int?) -> String? {
        let valid = { (value: Int?) in value.flatMap { $0 > 0 ? $0 : nil } }
        switch (valid(left), valid(right)) {
        case let (l?, r?): return "L \(l)% · R \(r)%"
        case let (l?, nil): return "L \(l)%"
        case let (nil, r?): return "R \(r)%"
        default: return valid(single).map { "\($0)%" }
        }
    }

    static func icon(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("beats") { return "beats.headphones" }
        return "headphones"
    }
}

/// The System module's background notices: the charger, low battery, headphones connecting,
/// memory pressure going critical and an app holding the CPU. Each part runs only while its
/// switch in Settings › General › Alerts is on. All event-driven except the busy-app check,
/// which samples processes every 30 s (see DECISIONS.md).
@MainActor
final class SystemAlerts: NSObject {
    private let activityCenter: ActivityCenter
    private let settings: SettingsStore
    private var settingsLoop: ObservationLoop?

    // Battery
    private var powerSource: CFRunLoopSource?
    private var lastBattery: BatteryReading?
    private var warned: Set<Int> = []

    // Headphones
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    /// Connected when watching began: the connect notification for them isn't news.
    private var connectedAtStart: Set<String> = []

    // Memory and CPU
    private var memorySource: DispatchSourceMemoryPressure?
    private var hogTask: Task<Void, Never>?
    private var hogStreaks: [Int32: Int] = [:]
    private var lastSamples: [Int32: ProcessSample] = [:]
    private var lastSampleAt: Date?
    private var ignoredHogs: Set<Int32> = []
    private static let hogInterval: Duration = .seconds(30)
    private let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    private enum ID {
        static let charging = "system.charging"
        static let lowBattery = "system.lowBattery"
        static let headphones = "system.headphones"
        static let memory = "system.memory"
        static let hog = "system.hog"
    }

    init(activityCenter: ActivityCenter, settings: SettingsStore) {
        self.activityCenter = activityCenter
        self.settings = settings
    }

    func start() {
        guard settingsLoop == nil else { return }
        settingsLoop = ObservationLoop(read: { [weak self] in
            guard let self else { return }
            _ = (settings.batteryAlerts, settings.airPodsAlerts, settings.systemAlerts)
        }) { [weak self] in self?.sync() }
        sync()
    }

    func stop() {
        settingsLoop?.cancel()
        settingsLoop = nil
        stopBattery()
        stopHeadphones()
        stopSystem()
    }

    private func sync() {
        guard settingsLoop != nil else { return }
        if settings.batteryAlerts { startBattery() } else { stopBattery() }
        if settings.airPodsAlerts { startHeadphones() } else { stopHeadphones() }
        if settings.systemAlerts { startSystem() } else { stopSystem() }
    }

    // MARK: Battery

    private func startBattery() {
        guard powerSource == nil else { return }
        lastBattery = BatteryReading.read()
        warned = []
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let alerts = Unmanaged<SystemAlerts>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { alerts.powerChanged() }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        powerSource = source
    }

    private func stopBattery() {
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .defaultMode) }
        powerSource = nil
        activityCenter.retract(id: ID.charging)
        activityCenter.retract(id: ID.lowBattery)
    }

    private func powerChanged() {
        guard let reading = BatteryReading.read() else { return }
        let result = BatteryAlerts.evaluate(previous: lastBattery, current: reading, warned: warned)
        lastBattery = reading
        warned = result.warned
        if !reading.onBattery { activityCenter.retract(id: ID.lowBattery) }
        for event in result.events {
            switch event {
            case .pluggedIn: showCharging(reading)
            case .low(let threshold): showLowBattery(reading, threshold: threshold)
            }
        }
    }

    private func showCharging(_ reading: BatteryReading) {
        let percent = Int(reading.percent.rounded())
        let detail = reading.percent >= 99 ? "Fully charged"
            : reading.minutesLeft.map { "\(SystemText.duration($0)) to full" } ?? (reading.isCharging ? "Charging" : "Plugged in")
        let notice = Notice(icon: "battery.100percent.bolt", tint: Theme.Colors.statusDone, title: reading.isCharging ? "Charging" : "Plugged in",
                            value: { _ in "\(percent)%" }, detail: { _ in detail }, level: reading.percent / 100)
        publish(notice, id: ID.charging, kind: .device, expiresAt: Date().addingTimeInterval(Theme.Motion.deviceNoticeDisplay))
    }

    private func showLowBattery(_ reading: BatteryReading, threshold: Int) {
        let percent = Int(reading.percent.rounded())
        let detail = reading.minutesLeft.map { "About \(SystemText.duration($0)) left" } ?? "Plug in soon"
        let notice = Notice(icon: threshold <= 10 ? "battery.0percent" : "battery.25percent", tint: Theme.Colors.statusFailed,
                            title: "Low battery", value: { _ in "\(percent)%" }, detail: { _ in detail }, level: reading.percent / 100)
        // The last warning stays until you plug in (or dismiss it).
        let last = threshold == BatteryAlerts.thresholds.min()
        publish(notice, id: ID.lowBattery, kind: .alert, expiresAt: last ? nil : Date().addingTimeInterval(Theme.Motion.alertDisplay))
    }

    // MARK: Headphones

    private func startHeadphones() {
        guard connectNotification == nil else { return }
        connectedAtStart = Set((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter { $0.isConnected() }.compactMap(\.addressString))
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))
    }

    private func stopHeadphones() {
        connectNotification?.unregister()
        connectNotification = nil
        disconnectNotifications.values.forEach { $0.unregister() }
        disconnectNotifications = [:]
        activityCenter.retract(id: ID.headphones)
    }

    // IOBluetooth calls these on its own queue, not the main thread: they only read the address
    // and hop to the main actor.
    @objc nonisolated private func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = device.addressString, device.deviceClassMajor == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio) else { return }
        Task { @MainActor [weak self] in self?.connected(address: address) }
    }

    @objc nonisolated private func deviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        Task { @MainActor [weak self] in self?.disconnectNotifications.removeValue(forKey: address)?.unregister() }
    }

    private func connected(address: String) {
        guard connectNotification != nil, let device = IOBluetoothDevice(addressString: address) else { return }
        if disconnectNotifications[address] == nil {
            disconnectNotifications[address] = device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:)))
        }
        // Already connected when watching began (or the app launched): not news.
        if connectedAtStart.remove(address) != nil { return }
        // Battery levels arrive a moment after the connection.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            self?.showHeadphones(address: address)
        }
    }

    private func showHeadphones(address: String) {
        guard connectNotification != nil, let device = IOBluetoothDevice(addressString: address), device.isConnected() else { return }
        // Undocumented IOBluetooth properties (looked up by name, so a removal just hides the levels).
        func level(_ key: String) -> Int? {
            device.responds(to: NSSelectorFromString(key)) ? (device.value(forKey: key) as? NSNumber)?.intValue : nil
        }
        let name = device.name ?? "Headphones"
        let battery = HeadphoneText.battery(left: level("batteryPercentLeft"), right: level("batteryPercentRight"), single: level("batteryPercentSingle"))
        let caseLevel = level("batteryPercentCase").flatMap { $0 > 0 ? "Case \($0)%" : nil }
        let notice = Notice(icon: HeadphoneText.icon(for: name), tint: Theme.Colors.textPrimary, title: name,
                            value: { _ in battery ?? "Connected" }, detail: { _ in caseLevel ?? "Connected" })
        publish(notice, id: ID.headphones, kind: .device, expiresAt: Date().addingTimeInterval(Theme.Motion.deviceNoticeDisplay))
    }

    // MARK: Memory pressure and busy apps

    private func startSystem() {
        guard memorySource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let event = self.memorySource?.data else { return }
                self.memoryPressureChanged(critical: event.contains(.critical))
            }
        }
        source.activate()
        memorySource = source
        hogTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.checkHogs()
                try? await Task.sleep(for: Self.hogInterval)
            }
        }
    }

    private func stopSystem() {
        memorySource?.cancel()
        memorySource = nil
        hogTask?.cancel()
        hogTask = nil
        hogStreaks = [:]
        lastSamples = [:]
        lastSampleAt = nil
        activityCenter.retract(id: ID.memory)
        activityCenter.retract(id: ID.hog)
    }

    private func memoryPressureChanged(critical: Bool) {
        guard critical else {
            activityCenter.retract(id: ID.memory)
            return
        }
        let samples = SystemMonitor.processSamples(timebase: timebase)
        let top = samples.max { $0.residentBytes < $1.residentBytes }
        let app = top.flatMap { NSRunningApplication(processIdentifier: $0.pid) }
        let name = app?.localizedName ?? top?.name ?? "An app"
        var actions: [Notice.Action] = []
        if let app { actions.append(.init(label: "Quit \(name)") { app.terminate() }) }
        let notice = Notice(icon: "memorychip", tint: Theme.Colors.statusFailed, title: "Memory pressure critical",
                            value: { _ in top.map { SystemMath.bytes($0.residentBytes) } ?? "" },
                            detail: { _ in "\(name) is using the most memory" }, actions: actions)
        publish(notice, id: ID.memory, kind: .alert)
    }

    private func checkHogs() {
        let now = Date()
        let samples = SystemMonitor.processSamples(timebase: timebase)
        defer {
            lastSamples = Dictionary(samples.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            lastSampleAt = now
        }
        guard let lastSampleAt else { return }
        let usages = SystemMath.topProcesses(previous: lastSamples, current: samples, seconds: now.timeIntervalSince(lastSampleAt),
                                             sort: .cpu, limit: 5)
        hogStreaks = HogDetector.streaks(previous: hogStreaks, usages: usages)
        let hog = usages.first { (hogStreaks[$0.pid] ?? 0) >= HogDetector.streakToReport && !ignoredHogs.contains($0.pid) && $0.pid != getpid() }
        guard let hog else {
            activityCenter.retract(id: ID.hog)
            return
        }
        let app = NSRunningApplication(processIdentifier: hog.pid)
        let name = app?.localizedName ?? hog.name
        var actions: [Notice.Action] = []
        if let app { actions.append(.init(label: "Quit") { [weak self] in
            app.terminate()
            self?.activityCenter.retract(id: ID.hog)
        }) }
        let percent = Int(hog.cpuPercent.rounded())
        let notice = Notice(icon: "flame.fill", tint: Theme.Colors.statusFailed, title: name, value: { _ in "\(percent)% CPU" },
                            detail: { _ in "Busy for over a minute" }, actions: actions)
        let pid = hog.pid
        activityCenter.publish(.notice(notice, id: ID.hog, kind: .alert, moduleID: .system) { [weak self] in
            self?.ignoredHogs.insert(pid)
            self?.activityCenter.retract(id: ID.hog)
        })
    }

    private func publish(_ notice: Notice, id: String, kind: LiveActivity.Kind, expiresAt: Date? = nil) {
        activityCenter.publish(.notice(notice, id: id, kind: kind, moduleID: .system, expiresAt: expiresAt) { [weak self] in
            self?.activityCenter.retract(id: id)
        })
    }
}

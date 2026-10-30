import SwiftUI

/// System tab: six graph tiles in two columns (CPU, memory, GPU, network, disk, battery, with
/// temperatures where the Mac reports them), Top processes with a sort menu, and a separate card
/// for what Notch's own modules are doing.
struct SystemPage: View {
    let monitor: SystemMonitor
    let registry: ModuleRegistry?

    var body: some View {
        HStack(spacing: Theme.Spacing.lg) {
            Grid(horizontalSpacing: Theme.Spacing.lg, verticalSpacing: Theme.Spacing.lg) {
                let tiles = SystemTiles.make(monitor)
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        SystemTileView(tile: tiles[row * 2])
                        SystemTileView(tile: tiles[row * 2 + 1])
                    }
                }
            }
            VStack(spacing: Theme.Spacing.lg) {
                SystemProcessesCard(monitor: monitor)
                if let registry { SystemNotchCard(monitor: monitor, registry: registry) }
            }
            .frame(width: Theme.Size.systemSideWidth)
        }
        .onAppear { monitor.beginSampling() }
        .onDisappear { monitor.endSampling() }
    }
}

/// One tile's content.
struct SystemTile: Identifiable {
    var id: String { name }
    let name: String
    var temperature: Double?
    let value: String
    let second: String
    let note: String
    let color: Color
    let series: [Double]
    var secondSeries: [Double]?
    var secondColor: Color?
    /// The graph's top: 100 for percentages, the series' own peak for rates.
    var scale: Double?
}

enum SystemTiles {
    @MainActor
    static func make(_ monitor: SystemMonitor) -> [SystemTile] {
        let s = monitor.snapshot
        let h = monitor.history
        let pressure = s.memoryPressure >= 4 ? "pressure critical" : s.memoryPressure >= 2 ? "pressure high" : "pressure normal"
        let swap = s.swapUsed > 0 ? " · \(SystemMath.bytes(s.swapUsed)) swap" : ""
        let battery = s.battery
        let batteryState: String = {
            guard let battery else { return "No battery" }
            if battery.isCharging { return battery.minutesLeft.map { "\(SystemText.duration($0)) to full" } ?? "Charging" }
            if !battery.onBattery { return "Plugged in" }
            return battery.minutesLeft.map { "\(SystemText.duration($0)) left" } ?? "On battery"
        }()
        let free = s.diskFree.map { SystemMath.bytes(UInt64(max($0, 0))) + " free" } ?? "—"
        return [
            SystemTile(name: "CPU", temperature: s.temperatures.cpu, value: SystemText.percent(s.cpuTotal),
                       second: "user \(Int(s.cpuUser.rounded())) · sys \(Int(s.cpuSystem.rounded()))",
                       note: "load \(String(format: "%.1f", s.loadAverage)) · \(s.cores) cores",
                       color: Theme.Colors.statusWorking, series: h["cpu"] ?? [], scale: 100),
            SystemTile(name: "Memory", value: SystemMath.bytes(s.memoryUsed), second: "of \(SystemMath.bytes(s.memoryTotal))",
                       note: pressure + swap, color: Theme.Colors.statusDone, series: h["memory"] ?? [], scale: 100),
            SystemTile(name: "GPU", temperature: s.temperatures.gpu, value: s.gpu.map(SystemText.percent) ?? "—",
                       second: "", note: SystemText.chipName, color: Theme.Colors.pomodoroLongBreak, series: h["gpu"] ?? [], scale: 100),
            SystemTile(name: "Network", value: "↓ " + SystemMath.bytesPerSecond(s.networkDown), second: "↑ " + SystemMath.bytesPerSecond(s.networkUp),
                       note: "Wi-Fi and Ethernet", color: Theme.Colors.statusWorking, series: h["down"] ?? [],
                       secondSeries: h["up"] ?? [], secondColor: Theme.Colors.pomodoroText),
            SystemTile(name: "Disk", temperature: s.temperatures.ssd, value: "R " + SystemMath.bytesPerSecond(s.diskRead),
                       second: "W " + SystemMath.bytesPerSecond(s.diskWrite), note: free, color: Theme.Colors.weatherSun,
                       series: h["read"] ?? [], secondSeries: h["write"] ?? [], secondColor: Theme.Colors.pomodoroText),
            SystemTile(name: "Battery", temperature: s.temperatures.battery, value: battery.map { SystemText.percent($0.percent) } ?? "—",
                       second: batteryState, note: battery?.health.map { "health \(Int($0.rounded()))%" + (battery?.cycleCount.map { " · \($0) cycles" } ?? "") } ?? "",
                       color: Theme.Colors.weatherSun, series: h["battery"] ?? [], scale: 100),
        ]
    }
}

/// Labels for the System page. Pure — tested.
enum SystemText {
    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    /// "5 h 10 min", "42 min".
    static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    /// "62°"; orange from `hot` up.
    static func temperature(_ celsius: Double) -> String { "\(Int(celsius.rounded()))°" }
    static let hot = 80.0

    static var chipName: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0)
        let name = String(cString: buffer)
        return name.isEmpty ? "GPU" : name
    }
}

private struct SystemTileView: View {
    let tile: SystemTile

    var body: some View {
        HStack(spacing: Theme.Spacing.lg) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    Text(tile.name)
                        .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                        .foregroundStyle(Theme.Colors.textSecondary)
                    if let celsius = tile.temperature {
                        Text(SystemText.temperature(celsius))
                            .font(Theme.Fonts.mono(Theme.FontSize.micro))
                            .foregroundStyle(celsius >= SystemText.hot ? Theme.Colors.pomodoroText : Theme.Colors.textTertiary)
                            .accessibilityLabel("\(Int(celsius.rounded())) degrees")
                    }
                }
                Text(tile.value)
                    .font(Theme.Fonts.mono(Theme.FontSize.title + 2, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !tile.second.isEmpty {
                    Text(tile.second)
                        .font(Theme.Fonts.mono(Theme.FontSize.micro))
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(tile.note)
                    .font(Theme.Fonts.ui(Theme.FontSize.micro))
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
            }
            .frame(width: Theme.Size.systemTileLabelWidth, alignment: .leading)
            SystemGraph(series: tile.series, color: tile.color, secondSeries: tile.secondSeries,
                        secondColor: tile.secondColor, scale: tile.scale)
        }
        .padding(.vertical, Theme.Spacing.md)
        .padding(.horizontal, Theme.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.innerCard + 4, style: .continuous).fill(Theme.Colors.surface))
        .accessibilityElement(children: .combine)
    }
}

/// A minute of history: a filled line, and a dashed second line (upload, writes).
private struct SystemGraph: View {
    let series: [Double]
    let color: Color
    var secondSeries: [Double]?
    var secondColor: Color?
    var scale: Double?

    var body: some View {
        GeometryReader { proxy in
            let top = scale ?? max(1, (series + (secondSeries ?? [])).max() ?? 1) * 1.15
            ZStack {
                area(series, in: proxy.size, top: top).fill(color.opacity(0.16))
                line(series, in: proxy.size, top: top).stroke(color, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                if let secondSeries, let secondColor {
                    line(secondSeries, in: proxy.size, top: top)
                        .stroke(secondColor, style: StrokeStyle(lineWidth: 1.3, lineJoin: .round, dash: [3, 2]))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func points(_ values: [Double], in size: CGSize, top: Double) -> [CGPoint] {
        let count = SystemMonitor.historyLength
        let step = size.width / CGFloat(max(count - 1, 1))
        let offset = count - values.count
        return values.enumerated().map { index, value in
            CGPoint(x: CGFloat(index + offset) * step,
                    y: size.height - CGFloat(min(max(value / top, 0), 1)) * (size.height - 2) - 1)
        }
    }

    private func line(_ values: [Double], in size: CGSize, top: Double) -> Path {
        Path { path in
            let points = points(values, in: size, top: top)
            guard let first = points.first else { return }
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
        }
    }

    private func area(_ values: [Double], in size: CGSize, top: Double) -> Path {
        Path { path in
            let points = points(values, in: size, top: top)
            guard let first = points.first, let last = points.last else { return }
            path.move(to: CGPoint(x: first.x, y: size.height))
            for point in points { path.addLine(to: point) }
            path.addLine(to: CGPoint(x: last.x, y: size.height))
            path.closeSubpath()
        }
    }
}

/// Top processes: name and percent, a bar underneath, the memory in grey beside the percent;
/// sorted by CPU, memory or disk.
private struct SystemProcessesCard: View {
    @Bindable var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("Top processes")
                    .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Spacing.sm)
                Menu {
                    Picker("Sort by", selection: $monitor.sort) {
                        ForEach(ProcessSort.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: 3) {
                        Text(monitor.sort.label)
                        Image(systemName: "chevron.down").font(Theme.Fonts.ui(Theme.FontSize.micro - 2, weight: .bold))
                    }
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Sort by \(monitor.sort.label)")
            }
            if monitor.processes.isEmpty {
                Text("Measuring…")
                    .font(Theme.Fonts.small)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            ForEach(monitor.processes) { process in
                VStack(spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                        Text(process.name)
                            .font(Theme.Fonts.small)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(amount(process))
                            .font(Theme.Fonts.mono(Theme.FontSize.micro))
                            .foregroundStyle(Theme.Colors.textTertiary)
                        Text(value(process))
                            .font(Theme.Fonts.mono(Theme.FontSize.caption))
                            .frame(width: Theme.Size.systemProcessValueWidth, alignment: .trailing)
                    }
                    ProgressLine(fraction: share(process), height: 3, fill: Theme.Colors.statusWorking)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.innerCard + 4, style: .continuous).fill(Theme.Colors.surface))
    }

    private func value(_ process: ProcessUsage) -> String {
        switch monitor.sort {
        case .cpu: String(format: process.cpuPercent < 1 ? "%.1f%%" : "%.0f%%", process.cpuPercent)
        case .memory: SystemMath.bytes(process.residentBytes)
        case .disk: SystemMath.bytesPerSecond(process.diskRate)
        }
    }

    /// The other measure, in grey beside the main one.
    private func amount(_ process: ProcessUsage) -> String {
        monitor.sort == .memory ? String(format: "%.0f%%", process.cpuPercent) : SystemMath.bytes(process.residentBytes)
    }

    private func share(_ process: ProcessUsage) -> Double {
        switch monitor.sort {
        case .cpu: process.cpuPercent / Double(max(monitor.snapshot.cores, 1)) / 100 * 2.4
        case .memory: Double(process.residentBytes) / Double(max(monitor.snapshot.memoryTotal, 1)) * 4
        case .disk: process.diskRate / max(monitor.processes.map(\.diskRate).max() ?? 1, 1)
        }
    }
}

/// What Notch itself is doing: its CPU and memory, and each module's activity.
private struct SystemNotchCard: View {
    let monitor: SystemMonitor
    let registry: ModuleRegistry

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Notch")
                    .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                Spacer(minLength: Theme.Spacing.sm)
                Text("\(String(format: "%.1f", monitor.ownCPU))% · \(SystemMath.bytes(monitor.ownMemory))")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            ForEach(registry.enabledModules.filter { $0.activity != nil && $0.activity?.level != .idle }, id: \.id) { module in
                if let activity = module.activity { row(module.title, activity) }
            }
            let idle = registry.enabledModules.filter { $0.activity?.level == .idle }.map(\.title)
            if !idle.isEmpty {
                HStack(spacing: Theme.Spacing.sm) {
                    dot(.idle)
                    Text(idle.joined(separator: ", ") + " idle")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.innerCard + 4, style: .continuous).fill(Theme.Colors.surface))
    }

    private func row(_ title: String, _ activity: ModuleActivity) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            dot(activity.level)
            (Text(title).fontWeight(.semibold) + Text(" · " + activity.detail).foregroundColor(Theme.Colors.textSecondary))
                .font(Theme.Fonts.caption)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action = activity.action {
                Button(action.label) { action.perform() }
                    .buttonStyle(.plain)
                    .font(Theme.Fonts.ui(Theme.FontSize.micro, weight: .semibold))
                    .padding(.horizontal, Theme.Spacing.sm)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Theme.Colors.chip))
            }
        }
    }

    private func dot(_ level: ModuleActivity.Level) -> some View {
        Circle()
            .fill(level == .active ? Theme.Colors.pomodoro : level == .background ? Theme.Colors.statusWorking : Theme.Colors.statusIdle)
            .frame(width: Theme.Size.tabDot, height: Theme.Size.tabDot)
            .accessibilityHidden(true)
    }
}

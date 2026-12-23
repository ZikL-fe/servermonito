import SwiftUI
import Charts

struct NodeOverviewView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme

    let node: ServerNode
    @Binding var selectedRange: MetricTimeRange
    var isLoadingDetail: Bool = false
    var isVisible: Bool = true
    var topInsetPadding: CGFloat = 6
    var onRefresh: () async -> Void = {}

    @State private var selectedPingIndex: Int = 0
    @State private var selectedPingTaskID: Int? = nil
    @State private var processSortTab: ProcessSortTab = .cpu
    @State private var processes: [ProcessInfoItem] = []
    @State private var isLoadingProcesses: Bool = false
    @State private var hasAttemptedProcessLoad: Bool = false
    @State private var processLoadError: String?
    @State private var activeToolSheet: ToolSheet?
    @State private var selectedSection: OverviewSection = .overview

    enum ProcessSortTab: String, CaseIterable, Identifiable {
        case cpu = "CPU"
        case mem = "MEM"
        var id: String { rawValue }
    }

    enum OverviewSection: String, CaseIterable, Identifiable {
        case overview = "概览"
        case network = "网络"
        case processes = "进程"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .overview: return "square.grid.2x2"
            case .network: return "network"
            case .processes: return "list.bullet"
            }
        }
    }

    enum ToolSheet: String, Identifiable {
        case vnstat
        case processes
        var id: String { rawValue }
    }

    /// Matches IMG_0150 / IMG_0151 dark navy gradient cards when `.gradient` card style or dark mode is active.
    private var isDarkCardSurface: Bool {
        appState.appearance.cardStyle == .gradient || colorScheme == .dark
    }

    private var cardPrimaryText: Color {
        isDarkCardSurface ? .white : .primary
    }

    private var cardSecondaryText: Color {
        isDarkCardSurface ? Color.white.opacity(0.60) : .secondary
    }

    private var isHistoricalMode: Bool {
        selectedRange != .realtime
    }

    private var historySnapshot: NodeHistorySnapshot? {
        guard isHistoricalMode else { return nil }
        return appState.historyCache[node.id]?[selectedRange]
    }

    private var isLoadingHistory: Bool {
        guard isHistoricalMode else { return false }
        return appState.isLoadingHistory(nodeID: node.id, range: selectedRange)
    }

    private var activePingTasks: [PingTaskSummary] {
        if isHistoricalMode {
            return historySnapshot?.pingTasks ?? []
        }
        return node.pingTasks
    }

    private func sortedProcesses(limit: Int) -> [ProcessInfoItem] {
        let sorted: [ProcessInfoItem]
        switch processSortTab {
        case .cpu:
            sorted = processes.sorted { $0.cpuPercent > $1.cpuPercent }
        case .mem:
            sorted = processes.sorted { $0.memoryBytes > $1.memoryBytes }
        }
        return Array(sorted.prefix(limit))
    }

    var body: some View {
        VStack(spacing: 0) {
            overviewSectionBar
                .nodeDetailCard(
                    cornerRadius: 22,
                    isDarkSurface: isDarkCardSurface,
                    isGlass: appState.appearance.enableLiquidGlass
                )
                .padding(.horizontal, 16)
                .padding(.top, topInsetPadding)
                .padding(.bottom, 10)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        Color.clear
                            .frame(height: 0)
                            .id("overview-scroll-top")
                        sectionContent
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 24)
                }
                .refreshable {
                    await onRefresh()
                    if selectedSection == .processes {
                        await loadProcesses(showSkeleton: false)
                    }
                }
                .onChange(of: selectedSection) { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("overview-scroll-top", anchor: .top)
                    }
                }
            }
        }
        .task(id: "\(node.id)-\(node.isOnline)-\(isVisible)-\(selectedSection.rawValue)") {
            guard isVisible, selectedSection == .processes else { return }
            await loadProcesses(showSkeleton: !hasAttemptedProcessLoad)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled { break }
                guard isVisible, selectedSection == .processes else { continue }
                await loadProcesses(showSkeleton: false)
            }
        }
        .task(id: "\(node.id)-\(selectedRange.rawValue)") {
            guard selectedRange != .realtime else { return }
            await appState.loadNodeHistory(node: node, range: selectedRange)
        }
        .onChange(of: activePingTasks.map(\.id)) { _, newIDs in
            if newIDs.isEmpty {
                selectedPingIndex = 0
                selectedPingTaskID = nil
            } else {
                if selectedPingIndex >= newIDs.count {
                    selectedPingIndex = newIDs.count - 1
                }
                if let currentID = selectedPingTaskID, !newIDs.contains(currentID) {
                    selectedPingTaskID = nil
                }
            }
        }
        .sheet(item: $activeToolSheet) { sheet in
            NavigationStack {
                switch sheet {
                case .vnstat:
                    VnStatTrafficView(node: node)
                case .processes:
                    ProcessManagerView(
                        node: node,
                        initialSortField: processSortTab == .cpu ? .cpu : .memory
                    )
                }
            }
        }
    }

    private var overviewSectionBar: some View {
        HStack(spacing: 4) {
            ForEach(OverviewSection.allCases) { section in
                let isSelected = selectedSection == section
                Button {
                    guard selectedSection != section else { return }
                    withAnimation(.snappy(duration: 0.2)) {
                        selectedSection = section
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: section.icon)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(section.rawValue)
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .foregroundStyle(
                        isSelected
                            ? (isDarkCardSurface ? Color(hex: "#0F172A") : Color.white)
                            : cardSecondaryText
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        isSelected
                            ? (isDarkCardSurface ? Color.white : Color(hex: "#3B82F6"))
                            : Color.clear,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(
            isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.06),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.05),
                    lineWidth: 0.7
                )
        )
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .overview:
            overviewSectionContent
        case .network:
            networkSectionContent
        case .processes:
            processesSectionContent
        }
    }

    @ViewBuilder
    private var overviewSectionContent: some View {
        hardwareSummaryCard
        if node.billing.trafficLimitBytes > 0 {
            trafficQuotaCard
        }
        timeRangeSelectorBar
        resourceMetricsGrid
        if shouldShowLoadAverageCard {
            loadAverageChartCard
        }
    }

    @ViewBuilder
    private var networkSectionContent: some View {
        timeRangeSelectorBar
        networkRateChartCard
        if appState.appearance.showPingAndLoss {
            pingLatencyLossCard
        }
        if node.capabilities.supportsVnStat && appState.appearance.enableTrafficStatsCard {
            vnStatQuickCard
        }
    }

    @ViewBuilder
    private var processesSectionContent: some View {
        inlineProcessesCard(limit: 25)
    }

    // MARK: - 1. Hardware & System Summary Card (IMG_0150)

    private var hardwareSummaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                RealFlagIconView(region: node.region, style: appState.appearance.flagStyle, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.name)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(cardPrimaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(node.panelName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                DetailOnlinePill(isOnline: node.isOnline, isDarkSurface: isDarkCardSurface)
            }

            InfoSubPill(
                icon: "cpu",
                label: "处理器",
                value: node.cpuName,
                customIcon: AnyView(
                    CPUVendorIconView(
                        cpuName: node.cpuName,
                        arch: node.arch,
                        size: 20
                    )
                ),
                isDarkSurface: isDarkCardSurface,
                allowShrink: false
            )

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                InfoSubPill(
                    icon: "server.rack",
                    label: "操作系统",
                    value: node.os,
                    customIcon: AnyView(
                        RealOSIconView(
                            osName: node.os,
                            osKind: node.osKind,
                            size: 19,
                            monochromeTint: cardPrimaryText
                        )
                    ),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "square.stack.3d.up",
                    label: "核心 / 架构",
                    value: node.cpuCores > 0
                        ? (node.arch.isEmpty ? "\(node.cpuCores) 核" : "\(node.cpuCores) 核 · \(node.arch)")
                        : node.arch,
                    iconColor: Color(hex: "#38BDF8"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "clock",
                    label: "运行时间",
                    value: Formatters.uptime(node.metrics.uptimeSeconds),
                    iconColor: Color(hex: "#818CF8"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "square.stack.3d.up",
                    label: "内存大小",
                    value: Formatters.bytes(node.metrics.ramTotalBytes),
                    iconColor: Color(hex: "#60A5FA"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "internaldrive",
                    label: "硬盘大小",
                    value: Formatters.bytes(node.metrics.diskTotalBytes),
                    iconColor: Color(hex: "#818CF8"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "gauge.with.dots.needle.33percent",
                    label: "负载 1 / 5 / 15",
                    value: String(format: "%.2f / %.2f / %.2f", node.metrics.load1, node.metrics.load5, node.metrics.load15),
                    iconColor: Color(hex: "#60A5FA"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "arrow.up.circle",
                    label: "上传总量",
                    value: Formatters.bytes(node.metrics.totalUpBytes),
                    iconColor: Color(hex: "#34D399"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "arrow.down.circle",
                    label: "下载总量",
                    value: Formatters.bytes(node.metrics.totalDownBytes),
                    iconColor: Color(hex: "#60A5FA"),
                    isDarkSurface: isDarkCardSurface
                )
            }
        }
        .padding(16)
        .nodeDetailCard(cornerRadius: 24, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 2. Inline Traffic Quota Card (IMG_0150)

    private var trafficQuotaCard: some View {
        let quota = TrafficQuotaMetrics(metrics: node.metrics, billing: node.billing)
        let iconTint = isDarkCardSurface ? quota.darkSurfaceAccentColor : quota.accentColor
        let percentForeground: Color = {
            switch quota.status {
            case .normal: return cardPrimaryText
            case .warning, .critical, .exceeded: return iconTint
            }
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: quota.isExceeded ? "exclamationmark.triangle.fill" : "chart.pie.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(iconTint)
                    .frame(width: 28, height: 28)
                    .background(quota.accentColor.opacity(0.16), in: Circle())
                Text("流量")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(cardPrimaryText)
                    .lineLimit(1)
                if let badgeTitle = quota.statusBadgeTitle {
                    Text(badgeTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(iconTint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(quota.accentColor.opacity(0.18), in: Capsule())
                        .lineLimit(1)
                        .fixedSize()
                }
                Spacer(minLength: 8)
                Text(quota.percentText)
                    .font(.system(size: 18, weight: .bold).monospacedDigit())
                    .foregroundStyle(percentForeground)
                    .lineLimit(1)
                    .fixedSize()
            }

            TrafficProgressBarView(
                quota: quota,
                trackColor: isDarkCardSurface ? Color.white.opacity(0.12) : Color.primary.opacity(0.08),
                height: 9,
                minFillWidth: 6
            )

            HStack {
                Text("\(Formatters.bytes(quota.usedBytes)) / \(Formatters.bytes(quota.limitBytes))")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(cardPrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if quota.isExceeded {
                    Text("超出 \(Formatters.bytes(quota.overageBytes))")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(iconTint)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .padding(16)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 2.5 Time-Range Selector (Komari TimeViewSelector)

    private var timeRangeSelectorBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                ForEach(MetricTimeRange.allCases) { range in
                    let isSelected = selectedRange == range
                    Button {
                        guard selectedRange != range else { return }
                        withAnimation(.snappy(duration: 0.18)) {
                            selectedRange = range
                        }
                    } label: {
                        Text(range.label)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(
                                isSelected
                                    ? (isDarkCardSurface ? Color(hex: "#0F172A") : Color.white)
                                    : cardSecondaryText
                            )
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                isSelected
                                    ? (isDarkCardSurface ? Color.white : Color(hex: "#3B82F6"))
                                    : Color.clear,
                                in: Capsule()
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.06),
                in: Capsule()
            )

            if isLoadingHistory {
                ProgressView()
                    .controlSize(.small)
                    .tint(isDarkCardSurface ? .white : Color(hex: "#3B82F6"))
                    .frame(width: 20, height: 20)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .nodeDetailCard(cornerRadius: 20, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 3. Ping Latency & Loss Card (IMG_0150: 20 Ticks + Historical Ping Line Chart)

    private static let pingSeriesPalette: [Color] = [
        Color(hex: "#38BDF8"),
        Color(hex: "#34D399"),
        Color(hex: "#F59E0B"),
        Color(hex: "#A78BFA"),
        Color(hex: "#F472B6"),
        Color(hex: "#FB7185")
    ]

    private func pingSeriesColor(for index: Int) -> Color {
        Self.pingSeriesPalette[index % Self.pingSeriesPalette.count]
    }

    private var pingLatencyLossCard: some View {
        let tasks = activePingTasks
        let hasChartableHistory = tasks.contains { task in
            task.history.contains { $0.latencyMs >= 0 } && task.history.count >= 2
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                MetricIconBadge(systemName: "antenna.radiowaves.left.and.right", tint: Color(hex: "#38BDF8"), size: 32)
                Text("网络延迟")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(cardPrimaryText)
                    .lineLimit(1)
                rangeChip
                Spacer(minLength: 6)
                if isLoadingHistory || (isLoadingDetail && !isHistoricalMode && tasks.isEmpty) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(cardSecondaryText)
                }
            }

            if isHistoricalMode {
                if isLoadingHistory && historySnapshot == nil {
                    pingChartSkeleton
                } else if tasks.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.caption)
                            .foregroundStyle(cardSecondaryText)
                        Text("当前时间段（\(selectedRange.label)）暂无延迟记录")
                            .font(.caption)
                            .foregroundStyle(cardSecondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                } else {
                    pingLatencyChartSection(tasks: tasks)
                }
            } else {
                realtimePingTicksContent

                if hasChartableHistory {
                    Divider()
                        .overlay(isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.06))
                    pingLatencyChartSection(tasks: tasks)
                }
            }
        }
        .padding(16)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    @ViewBuilder
    private var realtimePingTicksContent: some View {
        VStack(spacing: 10) {
            if isLoadingDetail && node.pingTasks.isEmpty {
                pingContentSkeleton
            } else if node.pingTasks.isEmpty {
                if let ms = node.metrics.latencyMs, ms >= 0 {
                    let fallbackTask = PingTaskSummary(
                        id: 0,
                        name: node.region.isEmpty ? "默认" : node.region,
                        type: "icmp",
                        target: "",
                        intervalSeconds: 60,
                        latestMs: ms,
                        avgMs: ms,
                        minMs: ms,
                        maxMs: ms,
                        lossPercent: 0,
                        history: [PingPoint(time: node.metrics.updatedAt, latencyMs: ms)]
                    )
                    PingTaskPanel(task: fallbackTask, isDarkSurface: isDarkCardSurface)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 13))
                            .foregroundStyle(cardSecondaryText)
                        Text("暂无延迟探测任务（在面板后台添加 Ping 任务后自动展示）")
                            .font(.system(size: 13))
                            .foregroundStyle(cardSecondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                }
            } else if appState.appearance.pingDisplayMode == .list && node.pingTasks.count > 1 {
                VStack(spacing: 14) {
                    ForEach(Array(node.pingTasks.enumerated()), id: \.element.id) { index, task in
                        PingTaskPanel(task: task, isDarkSurface: isDarkCardSurface)
                        if index < node.pingTasks.count - 1 {
                            Divider()
                                .overlay(isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.06))
                        }
                    }
                }
            } else {
                if node.pingTasks.count > 1 {
                    pingTaskPillSelector(tasks: node.pingTasks)
                }

                TabView(selection: $selectedPingIndex) {
                    ForEach(Array(node.pingTasks.enumerated()), id: \.element.id) { index, task in
                        PingTaskPanel(task: task, isDarkSurface: isDarkCardSurface)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 140)

                if node.pingTasks.count > 1 {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#38BDF8")).frame(width: 6, height: 6)
                        Text("\(clampedPingIndex + 1) / \(node.pingTasks.count)")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(cardSecondaryText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var clampedPingIndex: Int {
        let count = node.pingTasks.count
        guard count > 0 else { return 0 }
        return min(max(0, selectedPingIndex), count - 1)
    }

    private var pingContentSkeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonShimmerPill(width: 128, height: 13, isDarkSurface: isDarkCardSurface)
                    SkeletonShimmerPill(width: 96, height: 34, isDarkSurface: isDarkCardSurface)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 8) {
                    SkeletonShimmerPill(width: 48, height: 12, isDarkSurface: isDarkCardSurface)
                    SkeletonShimmerPill(width: 68, height: 24, isDarkSurface: isDarkCardSurface)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                SkeletonShimmerPill(width: 110, height: 12, isDarkSurface: isDarkCardSurface)
                HStack(spacing: 3) {
                    ForEach(0..<20, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(isDarkCardSurface ? Color.white.opacity(0.14) : Color.primary.opacity(0.08))
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                    }
                }
            }
        }
    }

    private func pingTaskPillSelector(tasks: [PingTaskSummary]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                    let isSelected = index == clampedPingIndex
                    let dotColor = PingTaskPanel.latencyColor(for: task.latestMs, isDarkSurface: isDarkCardSurface)
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            selectedPingIndex = index
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(isSelected ? selectedPillTextColor : dotColor)
                                .frame(width: 7, height: 7)
                            Text(task.name)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                            Text(task.latestMs >= 0 ? "\(task.latestMs)ms" : "超时")
                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                .foregroundStyle(isSelected ? selectedPillTextColor.opacity(0.72) : dotColor)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .foregroundStyle(isSelected ? selectedPillTextColor : cardPrimaryText.opacity(0.86))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            isSelected
                                ? selectedPillBackground
                                : (isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.06)),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var selectedPillTextColor: Color {
        isDarkCardSurface ? Color(hex: "#0F172A") : Color.white
    }

    private var selectedPillBackground: Color {
        isDarkCardSurface ? Color.white : Color(hex: "#3B82F6")
    }

    private var pingChartSkeleton: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonShimmerPill(width: 96, height: 42, isDarkSurface: isDarkCardSurface)
                }
                Spacer(minLength: 0)
            }
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isDarkCardSurface ? Color.white.opacity(0.06) : Color.primary.opacity(0.05))
                .frame(height: 156)
        }
    }

    @ViewBuilder
    private func pingLatencyChartSection(tasks: [PingTaskSummary]) -> some View {
        let displayedTasks: [(offset: Int, task: PingTaskSummary)] = {
            let indexed = Array(tasks.enumerated()).map { (offset: $0.offset, task: $0.element) }
            if let selectedID = selectedPingTaskID,
               let match = indexed.first(where: { $0.task.id == selectedID }) {
                return [match]
            }
            return indexed
        }()

        let focusedTask: PingTaskSummary? = {
            if let selectedID = selectedPingTaskID,
               let match = tasks.first(where: { $0.id == selectedID }) {
                return match
            }
            let safeIndex = min(max(0, selectedPingIndex), max(0, tasks.count - 1))
            return tasks.indices.contains(safeIndex) ? tasks[safeIndex] : tasks.first
        }()

        VStack(alignment: .leading, spacing: 10) {
            if tasks.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            selectedPingTaskID = nil
                        } label: {
                            Text("全部 (\(tasks.count))")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(
                                    selectedPingTaskID == nil
                                        ? (isDarkCardSurface ? Color(hex: "#0F172A") : Color.white)
                                        : cardSecondaryText
                                )
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    selectedPingTaskID == nil
                                        ? (isDarkCardSurface ? Color.white : Color(hex: "#3B82F6"))
                                        : (isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.06)),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)

                        ForEach(Array(tasks.enumerated()), id: \.element.id) { idx, task in
                            let isSelected = selectedPingTaskID == task.id
                            let dotColor = pingSeriesColor(for: idx)
                            Button {
                                selectedPingTaskID = isSelected ? nil : task.id
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(dotColor)
                                        .frame(width: 7, height: 7)
                                    Text(task.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(
                                    isSelected
                                        ? (isDarkCardSurface ? Color(hex: "#0F172A") : Color.white)
                                        : cardPrimaryText.opacity(0.86)
                                )
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected
                                        ? (isDarkCardSurface ? Color.white : dotColor)
                                        : (isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.06)),
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if let statsTask = focusedTask {
                pingStatsGrid(task: statsTask)
            }

            PingLatencyLineChartView(
                series: displayedTasks.map { item in
                    PingChartSeries(
                        task: item.task,
                        color: pingSeriesColor(for: item.offset)
                    )
                },
                range: selectedRange,
                isDarkSurface: isDarkCardSurface,
                secondaryTextColor: cardSecondaryText
            )
        }
    }

    private func pingStatsGrid(task: PingTaskSummary) -> some View {
        let latestText = task.latestMs >= 0 ? "\(task.latestMs)ms" : "超时"
        let avgText = task.avgMs >= 0 ? "\(task.avgMs)ms" : "--"
        let minText = task.minMs >= 0 ? "\(task.minMs)ms" : "--"
        let maxText = task.maxMs >= 0 ? "\(task.maxMs)ms" : "--"
        let lossText = String(format: "%.1f%%", task.lossPercent)
        let isDark = isDarkCardSurface
        let lossColor: Color = task.lossPercent <= 0.01
            ? Color(hex: isDark ? "#34D399" : "#059669")
            : (task.lossPercent < 5.0
                ? Color(hex: isDark ? "#F59E0B" : "#D97706")
                : Color(hex: isDark ? "#F87171" : "#DC2626"))

        var tiles: [(label: String, value: String, color: Color)] = [
            ("最新", latestText, cardPrimaryText),
            ("平均", avgText, Color(hex: isDark ? "#38BDF8" : "#0284C7")),
            ("最小", minText, Color(hex: isDark ? "#34D399" : "#059669")),
            ("最大", maxText, Color(hex: isDark ? "#F59E0B" : "#D97706")),
            ("丢包", lossText, lossColor)
        ]
        if let p50 = task.p50Ms, p50 >= 0 {
            tiles.append(("P50", "\(p50)ms", Color(hex: isDark ? "#A78BFA" : "#7C3AED")))
        }
        if let p99 = task.p99Ms, p99 >= 0 {
            tiles.append(("P99", "\(p99)ms", Color(hex: isDark ? "#F472B6" : "#DB2777")))
        }

        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(tiles.indices, id: \.self) { index in
                let tile = tiles[index]
                PingStatTile(
                    label: tile.label,
                    value: tile.value,
                    valueColor: tile.color,
                    isDarkSurface: isDarkCardSurface
                )
            }
        }
    }

    // MARK: - 4. Resource Metric Hero Cards (Komari-style large tiles)

    private var resourceMetricColumns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        }
        return [GridItem(.flexible(), spacing: 12)]
    }

    private var resourceMetricsGrid: some View {
        let cpuSamples: [MetricSample] = isHistoricalMode
            ? Self.historicalChartSamples(historySnapshot?.cpuHistory ?? [])
            : Self.chartSamples(node.cpuHistory, fallback: [MetricSample(timestamp: Date(), value: node.metrics.cpuPercent)])
        let displayedCpuPercent: Double = {
            if isHistoricalMode, let hist = historySnapshot?.cpuHistory, !hist.isEmpty {
                return hist.map(\.value).reduce(0, +) / Double(hist.count)
            }
            return node.metrics.cpuPercent
        }()

        let ramSamples: [MetricSample] = isHistoricalMode
            ? Self.historicalChartSamples(historySnapshot?.ramHistory ?? [])
            : Self.chartSamples(node.ramHistory, fallback: [MetricSample(timestamp: Date(), value: node.metrics.ramPercent, secondaryValue: node.metrics.swapPercent)])
        let displayedRamPercent: Double = {
            if isHistoricalMode, let hist = historySnapshot?.ramHistory, !hist.isEmpty {
                return hist.map(\.value).reduce(0, +) / Double(hist.count)
            }
            return node.metrics.ramPercent
        }()
        let displayedSwapPercent: Double = {
            if isHistoricalMode, let hist = historySnapshot?.ramHistory {
                let swapVals = hist.compactMap(\.secondaryValue)
                if !swapVals.isEmpty {
                    return swapVals.reduce(0, +) / Double(swapVals.count)
                }
            }
            return node.metrics.swapPercent
        }()

        let connSamples: [MetricSample] = isHistoricalMode
            ? Self.historicalChartSamples(historySnapshot?.connHistory ?? [])
            : Self.chartSamples(
                node.connHistory,
                fallback: [MetricSample(
                    timestamp: Date(),
                    value: Double(node.metrics.tcpConnections),
                    secondaryValue: Double(node.metrics.udpConnections),
                    tertiaryValue: Double(node.metrics.processCount)
                )]
            )
        let displayedTCP: Int = {
            if isHistoricalMode, let hist = historySnapshot?.connHistory, !hist.isEmpty {
                return Int((hist.map(\.value).reduce(0, +) / Double(hist.count)).rounded())
            }
            return node.metrics.tcpConnections
        }()
        let displayedUDP: Int = {
            if isHistoricalMode, let hist = historySnapshot?.connHistory {
                let vals = hist.compactMap(\.secondaryValue)
                if !vals.isEmpty {
                    return Int((vals.reduce(0, +) / Double(vals.count)).rounded())
                }
            }
            return node.metrics.udpConnections
        }()
        let displayedProcesses: Int = {
            if isHistoricalMode, let hist = historySnapshot?.connHistory {
                let vals = hist.compactMap(\.tertiaryValue)
                if !vals.isEmpty {
                    return Int((vals.reduce(0, +) / Double(vals.count)).rounded())
                }
            }
            return node.metrics.processCount
        }()

        let loadHistory = isHistoricalMode ? (historySnapshot?.loadHistory ?? []) : []
        let displayedLoad1: Double = {
            let values = loadHistory.map(\.value)
            guard !values.isEmpty else { return node.metrics.load1 }
            return values.reduce(0, +) / Double(values.count)
        }()
        let displayedLoad5: Double = {
            let values = loadHistory.compactMap(\.secondaryValue)
            guard !values.isEmpty else { return node.metrics.load5 }
            return values.reduce(0, +) / Double(values.count)
        }()
        let displayedLoad15: Double = {
            let values = loadHistory.compactMap(\.tertiaryValue)
            guard !values.isEmpty else { return node.metrics.load15 }
            return values.reduce(0, +) / Double(values.count)
        }()

        let displayedRamUsedBytes: Int64 = {
            if isHistoricalMode {
                return Int64(Double(node.metrics.ramTotalBytes) * displayedRamPercent / 100.0)
            }
            return node.metrics.ramUsedBytes
        }()
        let displayedSwapUsedBytes: Int64 = {
            if isHistoricalMode, node.metrics.swapTotalBytes > 0 {
                return Int64(Double(node.metrics.swapTotalBytes) * displayedSwapPercent / 100.0)
            }
            return node.metrics.swapUsedBytes
        }()

        return LazyVGrid(columns: resourceMetricColumns, spacing: 12) {
            cpuHeroCard(
                displayedPercent: displayedCpuPercent,
                samples: cpuSamples,
                load1: displayedLoad1,
                load5: displayedLoad5,
                load15: displayedLoad15
            )
            memoryHeroCard(
                displayedPercent: displayedRamPercent,
                swapPercent: displayedSwapPercent,
                ramUsedBytes: displayedRamUsedBytes,
                swapUsedBytes: displayedSwapUsedBytes,
                samples: ramSamples
            )
            diskHeroCard
            connectionProcessHeroCard(
                tcp: displayedTCP,
                udp: displayedUDP,
                processes: displayedProcesses,
                samples: connSamples
            )
        }
    }

    private var rangeChip: some View {
        Text(selectedRange.label)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(cardSecondaryText)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                isDarkCardSurface ? Color.white.opacity(0.10) : Color.primary.opacity(0.06),
                in: Capsule()
            )
            .lineLimit(1)
            .fixedSize()
    }

    private func temperatureTint(_ temperature: Double) -> Color {
        if temperature >= 80 { return Color(hex: "#F87171") }
        if temperature >= 65 { return Color(hex: "#F59E0B") }
        return Color(hex: "#34D399")
    }

    private func cpuHeroCard(
        displayedPercent: Double,
        samples: [MetricSample],
        load1: Double,
        load5: Double,
        load15: Double
    ) -> some View {
        let cpuTemp = node.metrics.temperatureCelsius
        let showsTemperature = !isHistoricalMode
            && appState.appearance.showCPUTemperature
            && (cpuTemp ?? 0) > 0

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                CPUVendorIconView(cpuName: node.cpuName, arch: node.arch, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isHistoricalMode ? "CPU 使用率均值" : "CPU 使用率")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(cardPrimaryText)
                        .lineLimit(1)
                    Text(node.cpuName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 6)
                if showsTemperature, let cpuTemp {
                    let tint = temperatureTint(cpuTemp)
                    HStack(spacing: 4) {
                        Image(systemName: "thermometer")
                            .font(.system(size: 11, weight: .semibold))
                        Text(String(format: "%.0f°C", cpuTemp))
                            .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    }
                    .foregroundStyle(tint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(tint.opacity(0.15), in: Capsule())
                    .lineLimit(1)
                    .fixedSize()
                } else if isHistoricalMode {
                    rangeChip
                }
            }

            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(String(format: "%.1f", displayedPercent))
                    .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(cardPrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("%")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundStyle(cardSecondaryText)
                Spacer(minLength: 8)
                Text(vendorShortName)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(cpuVendorAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        cpuVendorAccent.opacity(isDarkCardSurface ? 0.16 : 0.10),
                        in: Capsule()
                    )
                    .lineLimit(1)
                    .fixedSize()
            }

            MetricProgressBar(
                progress: displayedPercent / 100.0,
                tint: Color(hex: "#3B82F6"),
                isDarkSurface: isDarkCardSurface,
                height: 8
            )

            HStack(spacing: 8) {
                LoadAverageTile(label: "负载 1m", value: load1, tint: Color(hex: "#60A5FA"), isDarkSurface: isDarkCardSurface)
                LoadAverageTile(label: "负载 5m", value: load5, tint: Color(hex: "#38BDF8"), isDarkSurface: isDarkCardSurface)
                LoadAverageTile(label: "负载 15m", value: load15, tint: Color(hex: "#818CF8"), isDarkSurface: isDarkCardSurface)
            }

            SparklineView(
                samples: samples,
                color: Color(hex: "#3B82F6"),
                maxY: 100
            )
            .frame(height: 52)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func memoryHeroCard(
        displayedPercent: Double,
        swapPercent: Double,
        ramUsedBytes: Int64,
        swapUsedBytes: Int64,
        samples: [MetricSample]
    ) -> some View {
        let ramTint = Color(hex: "#A78BFA")
        let hasSwap = node.metrics.swapTotalBytes > 0

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                MetricIconBadge(systemName: "memorychip", tint: ramTint, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isHistoricalMode ? "内存占用均值" : "内存占用")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(cardPrimaryText)
                        .lineLimit(1)
                    Text("已用 \(Formatters.bytes(ramUsedBytes)) / \(Formatters.bytes(node.metrics.ramTotalBytes))")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                Spacer(minLength: 6)
                if hasSwap {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "Swap %.1f%%", swapPercent))
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundStyle(Color(hex: "#F59E0B"))
                        Text(Formatters.bytes(swapUsedBytes))
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(cardSecondaryText)
                    }
                    .lineLimit(1)
                    .fixedSize()
                } else if isHistoricalMode {
                    rangeChip
                }
            }

            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(String(format: "%.1f", displayedPercent))
                    .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(cardPrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("%")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundStyle(cardSecondaryText)
                Spacer(minLength: 8)
            }

            MetricProgressBar(
                progress: displayedPercent / 100.0,
                tint: Color(hex: "#8B5CF6"),
                isDarkSurface: isDarkCardSurface,
                height: 8
            )

            HStack(spacing: 6) {
                Circle()
                    .fill(Color(hex: "#A78BFA"))
                    .frame(width: 7, height: 7)
                Text("内存")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(cardSecondaryText)
                if hasSwap {
                    Spacer(minLength: 8)
                    Circle()
                        .fill(Color(hex: "#F59E0B"))
                        .frame(width: 7, height: 7)
                    Text("Swap \(Formatters.bytes(swapUsedBytes)) / \(Formatters.bytes(node.metrics.swapTotalBytes))")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }

            DualSparklineView(
                samples: samples,
                primaryColor: Color(hex: "#A78BFA"),
                secondaryColor: Color(hex: "#F59E0B"),
                maxY: 100
            )
            .frame(height: 52)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var diskHeroCard: some View {
        let diskTint = Color(hex: "#34D399")
        let percent = node.metrics.diskPercent
        let freeBytes = max(0, node.metrics.diskTotalBytes - node.metrics.diskUsedBytes)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                MetricIconBadge(systemName: "internaldrive", tint: diskTint, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("磁盘占用")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(cardPrimaryText)
                        .lineLimit(1)
                    Text("已用 \(Formatters.bytes(node.metrics.diskUsedBytes)) / \(Formatters.bytes(node.metrics.diskTotalBytes))")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                Spacer(minLength: 6)
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text(String(format: "%.1f", percent))
                            .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(cardPrimaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("%")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(cardSecondaryText)
                    }
                    MetricProgressBar(
                        progress: percent / 100.0,
                        tint: diskTint,
                        isDarkSurface: isDarkCardSurface,
                        height: 8
                    )
                    Text("剩余空间 \(Formatters.bytes(freeBytes))")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                RingGaugeView(
                    progress: percent / 100.0,
                    centerText: String(format: "%.0f%%", percent),
                    tint: diskTint,
                    lineWidth: 8
                )
                .foregroundStyle(cardPrimaryText)
                .frame(width: 78, height: 78)
                .fixedSize()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    private func connectionProcessHeroCard(
        tcp: Int,
        udp: Int,
        processes: Int,
        samples: [MetricSample]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                MetricIconBadge(systemName: "antenna.radiowaves.left.and.right", tint: Color(hex: "#60A5FA"), size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isHistoricalMode ? "连接与进程均值" : "连接与进程")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(cardPrimaryText)
                        .lineLimit(1)
                    Text("TCP / UDP 连接与进程数量")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if isHistoricalMode {
                    rangeChip
                }
            }

            HStack(spacing: 8) {
                MetricCountTile(count: tcp, label: "TCP", dotColor: Color(hex: "#F59E0B"), isDarkSurface: isDarkCardSurface)
                MetricCountTile(count: udp, label: "UDP", dotColor: Color(hex: "#F87171"), isDarkSurface: isDarkCardSurface)
                MetricCountTile(count: processes, label: "进程", dotColor: Color(hex: "#34D399"), isDarkSurface: isDarkCardSurface)
            }

            TriSparklineView(
                samples: samples,
                primaryColor: Color(hex: "#F59E0B"),
                secondaryColor: Color(hex: "#F87171"),
                tertiaryColor: Color(hex: "#34D399")
            )
            .frame(height: 52)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - 4.5 Historical Load Average Chart Card (负载信息)

    private var shouldShowLoadAverageCard: Bool {
        guard isHistoricalMode else { return false }
        return isLoadingHistory || !(historySnapshot?.loadHistory.isEmpty ?? true)
    }

    private var loadAverageChartCard: some View {
        let rawSamples = historySnapshot?.loadHistory ?? []
        let samples = Self.historicalChartSamples(rawSamples)
        let peakLoad = max(0.5, samples.flatMap { s in
            [s.value, s.secondaryValue ?? 0, s.tertiaryValue ?? 0]
        }.max() ?? 0.5)
        let ceiling = max(1.0, (peakLoad * 1.18 * 2.0).rounded(.up) / 2.0)
        let yMarks: [Double] = [ceiling * 0.25, ceiling * 0.5, ceiling * 0.75, ceiling]
        let minDate = samples.first?.timestamp ?? Date().addingTimeInterval(-60)
        let maxDate = samples.last?.timestamp ?? Date()
        let xDomain: ClosedRange<Date> = minDate < maxDate ? minDate...maxDate : minDate...minDate.addingTimeInterval(60)
        let xTicks = Self.boundaryTicks(minDate: xDomain.lowerBound, maxDate: xDomain.upperBound)
        let avgLoad1: Double = rawSamples.isEmpty ? node.metrics.load1 : (rawSamples.map(\.value).reduce(0, +) / Double(rawSamples.count))
        let maxLoad1: Double = rawSamples.map(\.value).max() ?? node.metrics.load1

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    MetricIconBadge(systemName: "gauge.with.dots.needle.33percent", tint: Color(hex: "#818CF8"), size: 32)
                    Text("系统负载")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(cardPrimaryText)
                        .lineLimit(1)
                    rangeChip
                }
                Spacer(minLength: 6)
                if !rawSamples.isEmpty {
                    HStack(spacing: 8) {
                        Text(String(format: "均 %.2f", avgLoad1))
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color(hex: "#818CF8"))
                        Text(String(format: "峰 %.2f", maxLoad1))
                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(cardSecondaryText)
                    }
                    .lineLimit(1)
                    .fixedSize()
                }
            }

            if isLoadingHistory && historySnapshot == nil {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isDarkCardSurface ? Color.white.opacity(0.06) : Color.primary.opacity(0.05))
                    .frame(height: 140)
            } else if samples.isEmpty {
                Text("当前时间段暂无负载记录")
                    .font(.system(size: 13))
                    .foregroundStyle(cardSecondaryText)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 4) {
                    Chart {
                        RuleMark(y: .value("Base", 0))
                            .foregroundStyle(isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.07))
                            .lineStyle(StrokeStyle(lineWidth: 0.6))

                        ForEach(samples, id: \.timestamp) { s in
                            AreaMark(
                                x: .value("Time", s.timestamp),
                                yStart: .value("Zero", 0),
                                yEnd: .value("Load1", max(0, s.value)),
                                series: .value("Series", "1m")
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Color(hex: "#818CF8").opacity(0.22), Color(hex: "#818CF8").opacity(0.0)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.linear)

                            LineMark(
                                x: .value("Time", s.timestamp),
                                y: .value("Load1", max(0, s.value)),
                                series: .value("Series", "1m")
                            )
                            .foregroundStyle(Color(hex: "#818CF8"))
                            .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.linear)

                            if let load5 = s.secondaryValue {
                                LineMark(
                                    x: .value("Time", s.timestamp),
                                    y: .value("Load5", max(0, load5)),
                                    series: .value("Series", "5m")
                                )
                                .foregroundStyle(Color(hex: "#38BDF8").opacity(0.85))
                                .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                                .interpolationMethod(.linear)
                            }
                            if let load15 = s.tertiaryValue {
                                LineMark(
                                    x: .value("Time", s.timestamp),
                                    y: .value("Load15", max(0, load15)),
                                    series: .value("Series", "15m")
                                )
                                .foregroundStyle(Color(hex: "#34D399").opacity(0.8))
                                .lineStyle(StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                                .interpolationMethod(.linear)
                            }
                        }
                    }
                    .chartLegend(.hidden)
                    .chartXScale(domain: xDomain)
                    .chartYScale(domain: 0...(ceiling * 1.1))
                    .chartYAxis {
                        AxisMarks(preset: .inset, position: .leading, values: yMarks) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                                .foregroundStyle(isDarkCardSurface ? Color.white.opacity(0.11) : Color.primary.opacity(0.09))
                            AxisValueLabel(verticalSpacing: 3) {
                                if let v = value.as(Double.self) {
                                    Text(String(format: "%.2f", v))
                                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                                        .foregroundStyle(cardSecondaryText)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: xTicks) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                                .foregroundStyle(isDarkCardSurface ? Color.white.opacity(0.07) : Color.primary.opacity(0.06))
                        }
                    }
                    .chartPlotStyle { $0.clipped() }
                    .transaction { $0.animation = nil }
                    .frame(height: 140)

                    ChartBoundaryAxisLabels(
                        ticks: xTicks,
                        range: selectedRange,
                        textColor: cardSecondaryText
                    )
                }
            }
        }
        .padding(16)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    private var cpuVendor: CPUVendor {
        CPUVendorCatalog.resolve(cpuName: node.cpuName, arch: node.arch)
    }

    private var cpuVendorAccent: Color {
        Color(hex: isDarkCardSurface ? cpuVendor.darkAccentHex : cpuVendor.accentHex)
    }

    private var vendorShortName: String {
        if cpuVendor == .generic {
            return node.arch.isEmpty ? "CPU" : node.arch
        }
        return cpuVendor.shortLabel
    }

    // MARK: - 5. Live Upload / Download Speed Chart (IMG_0151)

    struct NetSpeedChartSample: Identifiable, Equatable {
        let timestamp: Date
        let down: Double
        let up: Double
        var id: Date { timestamp }
    }

    private var networkRateChartCard: some View {
        let samples: [NetSpeedChartSample] = isHistoricalMode
            ? Self.historicalNetSamples(historySnapshot?.netHistory ?? [])
            : Self.normalizedNetSamples(
                node.netHistory,
                currentDown: node.metrics.netDownBps,
                currentUp: node.metrics.netUpBps,
                fallbackTimestamp: node.metrics.updatedAt
            )
        let peakRate = samples.map { max($0.down, $0.up) }.max() ?? 0
        let chartCeiling = Self.niceSpeedCeiling(for: peakRate)
        let yMarks: [Double] = [
            chartCeiling * 0.25,
            chartCeiling * 0.50,
            chartCeiling * 0.75,
            chartCeiling
        ]
        let minDate = samples.first?.timestamp ?? node.metrics.updatedAt
        let maxDate = samples.last?.timestamp ?? minDate.addingTimeInterval(2.5)
        let xDomain: ClosedRange<Date> = minDate < maxDate
            ? minDate...maxDate
            : minDate...minDate.addingTimeInterval(2.5)
        let xTicks = Self.boundaryTicks(minDate: xDomain.lowerBound, maxDate: xDomain.upperBound)
        let displayedDownBps: Int64 = {
            if isHistoricalMode {
                guard !samples.isEmpty else { return 0 }
                return Int64((samples.map(\.down).reduce(0, +) / Double(samples.count)).rounded())
            }
            return node.metrics.netDownBps
        }()
        let displayedUpBps: Int64 = {
            if isHistoricalMode {
                guard !samples.isEmpty else { return 0 }
                return Int64((samples.map(\.up).reduce(0, +) / Double(samples.count)).rounded())
            }
            return node.metrics.netUpBps
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                networkRateTitle
                Spacer(minLength: 6)
                if isHistoricalMode {
                    rangeChip
                }
            }

            HStack(spacing: 10) {
                SpeedHeroTile(
                    title: isHistoricalMode ? "平均下载" : "下载速率",
                    icon: "arrow.down",
                    value: Formatters.speed(displayedDownBps),
                    tint: Color(hex: "#60A5FA"),
                    isDarkSurface: isDarkCardSurface
                )
                SpeedHeroTile(
                    title: isHistoricalMode ? "平均上传" : "上传速率",
                    icon: "arrow.up",
                    value: Formatters.speed(displayedUpBps),
                    tint: Color(hex: "#34D399"),
                    isDarkSurface: isDarkCardSurface
                )
            }

            if isHistoricalMode && isLoadingHistory && historySnapshot == nil {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isDarkCardSurface ? Color.white.opacity(0.06) : Color.primary.opacity(0.05))
                    .frame(height: 204)
            } else if isHistoricalMode && samples.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 13))
                        .foregroundStyle(cardSecondaryText)
                    Text("当前时间段（\(selectedRange.label)）暂无速率记录")
                        .font(.system(size: 13))
                        .foregroundStyle(cardSecondaryText)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 28)
            } else {
                VStack(spacing: 4) {
                    Chart {
                        RuleMark(y: .value("Base", 0))
                            .foregroundStyle(isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.07))
                            .lineStyle(StrokeStyle(lineWidth: 0.6))

                        ForEach(samples) { s in
                            AreaMark(
                                x: .value("Time", s.timestamp),
                                yStart: .value("Zero", 0),
                                yEnd: .value("Download", s.down),
                                series: .value("Series", "下载")
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Color(hex: "#60A5FA").opacity(0.24), Color(hex: "#60A5FA").opacity(0.0)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.linear)

                            LineMark(
                                x: .value("Time", s.timestamp),
                                y: .value("Download", s.down),
                                series: .value("Series", "下载")
                            )
                            .foregroundStyle(Color(hex: "#60A5FA"))
                            .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.linear)

                            AreaMark(
                                x: .value("Time", s.timestamp),
                                yStart: .value("Zero", 0),
                                yEnd: .value("Upload", s.up),
                                series: .value("Series", "上传")
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Color(hex: "#34D399").opacity(0.18), Color(hex: "#34D399").opacity(0.0)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.linear)

                            LineMark(
                                x: .value("Time", s.timestamp),
                                y: .value("Upload", s.up),
                                series: .value("Series", "上传")
                            )
                            .foregroundStyle(Color(hex: "#34D399"))
                            .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.linear)
                        }
                    }
                    .chartLegend(.hidden)
                    .chartXScale(domain: xDomain)
                    .chartYScale(domain: 0...(chartCeiling * 1.14))
                    .chartYAxis {
                        AxisMarks(preset: .inset, position: .leading, values: yMarks) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                                .foregroundStyle(isDarkCardSurface ? Color.white.opacity(0.11) : Color.primary.opacity(0.09))
                            AxisValueLabel(verticalSpacing: 3) {
                                if let v = value.as(Double.self) {
                                    Text(Formatters.speed(Int64(v.rounded())))
                                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                                        .foregroundStyle(cardSecondaryText)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: xTicks) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                                .foregroundStyle(isDarkCardSurface ? Color.white.opacity(0.07) : Color.primary.opacity(0.06))
                        }
                    }
                    .chartPlotStyle { plotArea in
                        plotArea.clipped()
                    }
                    .transaction { $0.animation = nil }
                    .frame(height: 204)

                    ChartBoundaryAxisLabels(
                        ticks: xTicks,
                        range: selectedRange,
                        textColor: cardSecondaryText
                    )
                }
            }
        }
        .padding(16)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    private var networkRateTitle: some View {
        HStack(spacing: 10) {
            MetricIconBadge(systemName: "waveform.path.ecg", tint: Color(hex: "#60A5FA"), size: 32)
            Text("网络流量")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(cardPrimaryText)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    // MARK: - 6. Inline Process Card (IMG_0151: CPU|MEM Toggle + 全部 + Top 5 / Skeletons)

    private func inlineProcessesCard(limit: Int = 5) -> some View {
        let topProcesses = sortedProcesses(limit: limit)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    MetricIconBadge(systemName: "list.bullet", tint: Color(hex: "#60A5FA"), size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("进程")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(cardPrimaryText)
                            .lineLimit(1)
                        if limit > 5, !processes.isEmpty {
                            Text("共 \(processes.count) 个")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(cardSecondaryText)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 4)

                // Segmented CPU | MEM toggle pill matching IMG_0151
                HStack(spacing: 2) {
                    ForEach(ProcessSortTab.allCases) { tab in
                        let isSelected = processSortTab == tab
                        Button {
                            withAnimation(.snappy(duration: 0.18)) {
                                processSortTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(
                                    isSelected
                                        ? (isDarkCardSurface ? Color(hex: "#0F172A") : Color.white)
                                        : cardSecondaryText
                                )
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected
                                        ? (isDarkCardSurface ? Color.white : Color.blue)
                                        : Color.clear,
                                    in: Capsule()
                                )
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(
                    isDarkCardSurface ? Color.white.opacity(0.14) : Color.primary.opacity(0.08),
                    in: Capsule()
                )

                if node.capabilities.supportsProcesses {
                    Button {
                        activeToolSheet = .processes
                    } label: {
                        HStack(spacing: 3) {
                            Text("全部")
                                .font(.system(size: 12.5, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(Color(hex: "#60A5FA"))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            Color(hex: "#3B82F6").opacity(isDarkCardSurface ? 0.18 : 0.10),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if !node.capabilities.supportsProcesses {
                Text("当前面板暂不支持远程进程列表读取")
                    .font(.system(size: 13))
                    .foregroundStyle(cardSecondaryText)
                    .padding(.vertical, 8)
            } else if !hasAttemptedProcessLoad || (isLoadingProcesses && processes.isEmpty) {
                VStack(spacing: 16) {
                    ForEach(0..<5, id: \.self) { _ in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 6) {
                                SkeletonShimmerPill(width: 140, height: 12, isDarkSurface: isDarkCardSurface)
                                SkeletonShimmerPill(width: 112, height: 10, isDarkSurface: isDarkCardSurface)
                            }
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 5) {
                                SkeletonShimmerPill(width: 46, height: 10, isDarkSurface: isDarkCardSurface)
                                SkeletonShimmerPill(width: 54, height: 13, isDarkSurface: isDarkCardSurface)
                            }
                            VStack(alignment: .trailing, spacing: 5) {
                                SkeletonShimmerPill(width: 42, height: 10, isDarkSurface: isDarkCardSurface)
                                SkeletonShimmerPill(width: 58, height: 13, isDarkSurface: isDarkCardSurface)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            } else if let processLoadError, processes.isEmpty {
                HStack(spacing: 8) {
                    Text(processLoadError)
                        .font(.system(size: 13))
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    Button("重试") {
                        Task { await loadProcesses(showSkeleton: true) }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: "#60A5FA"))
                    .fixedSize()
                }
                .padding(.vertical, 6)
            } else if topProcesses.isEmpty {
                HStack {
                    Text("暂无进程数据")
                        .font(.system(size: 13))
                        .foregroundStyle(cardSecondaryText)
                    Spacer()
                    Button("刷新") {
                        Task { await loadProcesses(showSkeleton: true) }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: "#60A5FA"))
                }
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(topProcesses.enumerated()), id: \.element.id) { index, proc in
                        Button {
                            activeToolSheet = .processes
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(proc.name)
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .foregroundStyle(cardPrimaryText)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Text("PID \(proc.pid) · \(proc.command.isEmpty ? proc.user : proc.command)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(cardSecondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer(minLength: 6)

                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("CPU")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(cardSecondaryText)
                                    Text(String(format: "%.1f%%", proc.cpuPercent))
                                        .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                                        .foregroundStyle(Color(hex: isDarkCardSurface ? "#60A5FA" : "#2563EB"))
                                }
                                .frame(minWidth: 52, alignment: .trailing)
                                .lineLimit(1)

                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("内存")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(cardSecondaryText)
                                    Text(Formatters.bytes(proc.memoryBytes))
                                        .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                                        .foregroundStyle(Color(hex: isDarkCardSurface ? "#34D399" : "#059669"))
                                }
                                .frame(minWidth: 62, alignment: .trailing)
                                .lineLimit(1)
                            }
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if index < topProcesses.count - 1 {
                            Divider()
                                .opacity(isDarkCardSurface ? 0.25 : 0.5)
                        }
                    }
                }
            }
        }
        .padding(16)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 7. Optional vnStat Quick Entry

    private var vnStatQuickCard: some View {
        Button {
            activeToolSheet = .vnstat
        } label: {
            HStack(spacing: 10) {
                MetricIconBadge(systemName: "chart.bar.xaxis", tint: Color(hex: "#60A5FA"), size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("流量统计 (vnStat)")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(cardPrimaryText)
                        .lineLimit(1)
                    Text("查看按天 / 按月接口流量报表")
                        .font(.system(size: 12))
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(cardSecondaryText)
            }
            .padding(16)
            .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Loaders & Helpers

    private func loadProcesses(showSkeleton: Bool) async {
        guard node.capabilities.supportsProcesses else {
            hasAttemptedProcessLoad = true
            return
        }
        guard node.isOnline else {
            hasAttemptedProcessLoad = true
            processLoadError = "节点离线，无法获取进程列表"
            return
        }
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else {
            hasAttemptedProcessLoad = true
            return
        }
        if showSkeleton { isLoadingProcesses = true }
        defer {
            isLoadingProcesses = false
            hasAttemptedProcessLoad = true
        }
        let adapter = appState.adapter(for: panel)
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        do {
            let list = try await adapter.fetchProcesses(node: node, secrets: secrets)
            processes = list
            processLoadError = nil
        } catch {
            if processes.isEmpty {
                processLoadError = "无法读取进程（需管理员权限或支持远程命令）"
            }
        }
    }

    static func normalizedNetSamples(
        _ raw: [MetricSample],
        currentDown: Int64,
        currentUp: Int64,
        fallbackTimestamp: Date = Date(),
        maxPoints: Int = KomariAdapter.realtimeHistoryLimit
    ) -> [NetSpeedChartSample] {
        let sorted = KomariAdapter.deduplicatedSortedFIFO(raw, maxCount: max(1, maxPoints))
        if sorted.isEmpty {
            let d = Double(max(0, currentDown))
            let u = Double(max(0, currentUp))
            return [
                NetSpeedChartSample(timestamp: fallbackTimestamp.addingTimeInterval(-2.5), down: d, up: u),
                NetSpeedChartSample(timestamp: fallbackTimestamp, down: d, up: u)
            ]
        }
        if sorted.count == 1, let only = sorted.first {
            let d = max(0, only.value)
            let u = max(0, only.secondaryValue ?? 0)
            return [
                NetSpeedChartSample(timestamp: only.timestamp.addingTimeInterval(-2.5), down: d, up: u),
                NetSpeedChartSample(timestamp: only.timestamp, down: d, up: u)
            ]
        }
        return sorted.map { sample in
            NetSpeedChartSample(
                timestamp: sample.timestamp,
                down: max(0, sample.value),
                up: max(0, sample.secondaryValue ?? 0)
            )
        }
    }

    static func niceSpeedCeiling(for peakRate: Double) -> Double {
        let target = max(4096.0, peakRate * 1.15)
        var unit = 1024.0 // 1 KB/s
        while target > unit * 1024.0 {
            unit *= 1024.0
        }
        let normalized = target / unit
        let niceFactors: [Double] = [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10, 12, 16, 20, 25, 32, 40, 50, 64, 80, 100, 128, 160, 200, 256, 320, 400, 512, 640, 800, 1024]
        let chosen = niceFactors.first(where: { $0 >= normalized }) ?? ceil(normalized)
        return chosen * unit
    }

    private static func chartSamples(_ raw: [MetricSample], fallback: [MetricSample]) -> [MetricSample] {
        let base = KomariAdapter.deduplicatedSortedFIFO(raw.isEmpty ? fallback : raw, maxCount: KomariAdapter.realtimeHistoryLimit)
        if base.count == 1, let only = base.first {
            let earlier = MetricSample(
                timestamp: only.timestamp.addingTimeInterval(-5),
                value: only.value,
                secondaryValue: only.secondaryValue,
                tertiaryValue: only.tertiaryValue
            )
            return [earlier, only]
        }
        return base
    }

    static func deduplicatedSortedHistorical(_ raw: [MetricSample]) -> [MetricSample] {
        guard !raw.isEmpty else { return [] }
        let sorted = raw.sorted { $0.timestamp < $1.timestamp }
        var deduped: [MetricSample] = []
        deduped.reserveCapacity(sorted.count)
        for sample in sorted {
            if let last = deduped.last,
               abs(last.timestamp.timeIntervalSince(sample.timestamp)) < 0.001 {
                deduped[deduped.count - 1] = sample
            } else {
                deduped.append(sample)
            }
        }
        return deduped
    }

    static func historicalChartSamples(_ raw: [MetricSample]) -> [MetricSample] {
        let base = deduplicatedSortedHistorical(raw)
        if base.count == 1, let only = base.first {
            let earlier = MetricSample(
                timestamp: only.timestamp.addingTimeInterval(-60),
                value: only.value,
                secondaryValue: only.secondaryValue,
                tertiaryValue: only.tertiaryValue
            )
            return [earlier, only]
        }
        return base
    }

    static func historicalNetSamples(_ raw: [MetricSample]) -> [NetSpeedChartSample] {
        let base = deduplicatedSortedHistorical(raw)
        if base.isEmpty { return [] }
        if base.count == 1, let only = base.first {
            let d = max(0, only.value)
            let u = max(0, only.secondaryValue ?? 0)
            return [
                NetSpeedChartSample(timestamp: only.timestamp.addingTimeInterval(-60), down: d, up: u),
                NetSpeedChartSample(timestamp: only.timestamp, down: d, up: u)
            ]
        }
        return base.map { sample in
            NetSpeedChartSample(
                timestamp: sample.timestamp,
                down: max(0, sample.value),
                up: max(0, sample.secondaryValue ?? 0)
            )
        }
    }

    static func boundaryTicks(minDate: Date, maxDate: Date) -> [Date] {
        let span = maxDate.timeIntervalSince(minDate)
        guard span > 1 else { return [minDate, maxDate] }
        let midDate = minDate.addingTimeInterval(span / 2.0)
        return [minDate, midDate, maxDate]
    }
}

// MARK: - Ping 20-Tick Pair Row (IMG_0150)

private struct PingTaskPanel: View {
    let task: PingTaskSummary
    let isDarkSurface: Bool

    static func latencyColor(for ms: Int, isDarkSurface: Bool) -> Color {
        if ms < 0 { return Color(hex: isDarkSurface ? "#EF4444" : "#DC2626") }
        if ms < 120 { return Color(hex: isDarkSurface ? "#22C55E" : "#16A34A") }
        if ms < 220 { return Color(hex: isDarkSurface ? "#F59E0B" : "#D97706") }
        return Color(hex: isDarkSurface ? "#EF4444" : "#DC2626")
    }

    static func lossColor(for loss: Double, isDarkSurface: Bool) -> Color {
        if loss <= 0.01 { return Color(hex: isDarkSurface ? "#22C55E" : "#16A34A") }
        if loss < 5.0 { return Color(hex: isDarkSurface ? "#F59E0B" : "#D97706") }
        return Color(hex: isDarkSurface ? "#EF4444" : "#DC2626")
    }

    private static func msText(_ value: Int) -> String {
        value >= 0 ? "\(value)ms" : "--"
    }

    var body: some View {
        let latestColor = Self.latencyColor(for: task.latestMs, isDarkSurface: isDarkSurface)
        let lossTint = Self.lossColor(for: task.lossPercent, isDarkSurface: isDarkSurface)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时延迟 · \(task.name)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isDarkSurface ? Color.white.opacity(0.62) : Color.secondary)
                        .lineLimit(1)
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text(task.latestMs >= 0 ? "\(task.latestMs)" : "--")
                            .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(latestColor)
                            .lineLimit(1)
                        Text(task.latestMs >= 0 ? "ms" : "超时")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(latestColor)
                            .lineLimit(1)
                    }
                    if task.latestMs >= 0 {
                        Text("均 \(Self.msText(task.avgMs)) · 低 \(Self.msText(task.minMs)) · 高 \(Self.msText(task.maxMs))")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(isDarkSurface ? Color.white.opacity(0.56) : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("丢包率")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isDarkSurface ? Color.white.opacity(0.58) : Color.secondary)
                    Text(String(format: "%.1f%%", task.lossPercent))
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(lossTint)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            PingTaskTicksRow(task: task, isDarkSurface: isDarkSurface)
        }
    }
}

private struct PingTaskTicksRow: View {
    let task: PingTaskSummary
    let isDarkSurface: Bool

    private let tickCount = 20

    private var recentSlots: [PingPoint?] {
        var sorted = task.history.sorted { $0.time < $1.time }
        if sorted.isEmpty && (task.latestMs >= 0 || task.lossPercent > 0) {
            sorted = [PingPoint(time: Date(), latencyMs: task.latestMs)]
        }
        let tail = Array(sorted.suffix(tickCount))
        if tail.count >= tickCount {
            return tail.map { Optional($0) }
        }
        let missing = Array(repeating: Optional<PingPoint>.none, count: tickCount - tail.count)
        return missing + tail.map { Optional($0) }
    }

    var body: some View {
        let slots = recentSlots
        let mutedTick = isDarkSurface ? Color.white.opacity(0.24) : Color.primary.opacity(0.14)
        let secondaryColor = isDarkSurface ? Color.white.opacity(0.62) : Color.secondary

        HStack(spacing: 14) {
            // Latency 20-bar ticks
            VStack(alignment: .leading, spacing: 7) {
                Text("延迟 · 近 20 次")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                HStack(spacing: 3) {
                    ForEach(0..<tickCount, id: \.self) { idx in
                        let point = slots[idx]
                        let color: Color = {
                            guard let point else { return mutedTick }
                            if point.latencyMs < 0 { return Color(hex: "#EF4444") }
                            if point.latencyMs >= 220 { return Color(hex: "#F59E0B") }
                            return Color(hex: "#22C55E")
                        }()
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(color)
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                    }
                }
            }
            .frame(maxWidth: .infinity)

            // Packet Loss 20-bar ticks
            VStack(alignment: .leading, spacing: 7) {
                Text("丢包 · 近 20 次")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                HStack(spacing: 3) {
                    ForEach(0..<tickCount, id: \.self) { idx in
                        let point = slots[idx]
                        let color: Color = {
                            guard let point else { return mutedTick }
                            if point.latencyMs < 0 { return Color(hex: "#EF4444") }
                            return Color(hex: "#22C55E").opacity(0.68)
                        }()
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(color)
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Ping Latency Line Chart & Komari Axis Helpers

private enum ChartAxisDateFormatter {
    static let hm: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    static let mdHm: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()

    static let md: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM/dd"
        return f
    }()

    static func format(_ date: Date, for range: MetricTimeRange) -> String {
        switch range {
        case .realtime, .hours6, .hours12:
            return hm.string(from: date)
        case .day1:
            return mdHm.string(from: date)
        case .day30:
            return md.string(from: date)
        }
    }
}

private struct ChartBoundaryAxisLabels: View {
    let ticks: [Date]
    let range: MetricTimeRange
    let textColor: Color

    var body: some View {
        if ticks.count >= 3 {
            HStack(spacing: 4) {
                Text(ChartAxisDateFormatter.format(ticks[0], for: range))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(ChartAxisDateFormatter.format(ticks[1], for: range))
                    .frame(maxWidth: .infinity, alignment: .center)
                Text(ChartAxisDateFormatter.format(ticks[2], for: range))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
            .foregroundStyle(textColor)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        } else if ticks.count == 2 {
            HStack(spacing: 4) {
                Text(ChartAxisDateFormatter.format(ticks[0], for: range))
                Spacer(minLength: 4)
                Text(ChartAxisDateFormatter.format(ticks[1], for: range))
            }
            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
            .foregroundStyle(textColor)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
    }
}

private struct PingStatTile: View {
    let label: String
    let value: String
    let valueColor: Color
    let isDarkSurface: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isDarkSurface ? Color.white.opacity(0.58) : Color.secondary)
            Text(value)
                .font(.system(size: 15.5, weight: .bold).monospacedDigit())
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            isDarkSurface ? Color.white.opacity(0.055) : Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }
}

private struct PingChartSeries: Identifiable {
    let task: PingTaskSummary
    let color: Color
    var id: Int { task.id }
}

private struct PingChartPoint: Identifiable {
    let id: String
    let time: Date
    let latencyMs: Double
}

private struct PingChartSegment: Identifiable {
    let id: String
    let color: Color
    let points: [PingChartPoint]
}

private struct PingLatencyLineChartView: View {
    let series: [PingChartSeries]
    let range: MetricTimeRange
    let isDarkSurface: Bool
    let secondaryTextColor: Color

    private var gapThresholdSeconds: TimeInterval {
        switch range {
        case .realtime: return 300
        case .hours6: return 1800
        case .hours12: return 3600
        case .day1: return 7200
        case .day30: return 86_400 * 1.5
        }
    }

    private func buildChartData() -> (segments: [PingChartSegment], minDate: Date, maxDate: Date, maxLatency: Double) {
        var segments: [PingChartSegment] = []
        var minDate: Date?
        var maxDate: Date?
        var maxLatency: Double = 0

        for item in series {
            let sorted = item.task.history.sorted { $0.time < $1.time }
            var deduped: [PingPoint] = []
            deduped.reserveCapacity(sorted.count)
            for pt in sorted {
                if let last = deduped.last, abs(last.time.timeIntervalSince(pt.time)) < 0.001 {
                    deduped[deduped.count - 1] = pt
                } else {
                    deduped.append(pt)
                }
            }

            let effectiveGap = max(gapThresholdSeconds, Double(max(item.task.intervalSeconds, 60)) * 3.5)
            var currentPoints: [PingChartPoint] = []
            var segIndex = 0
            var lastValidTime: Date?

            for (ptIdx, pt) in deduped.enumerated() {
                if minDate == nil || pt.time < minDate! { minDate = pt.time }
                if maxDate == nil || pt.time > maxDate! { maxDate = pt.time }

                if pt.latencyMs < 0 {
                    if !currentPoints.isEmpty {
                        segments.append(PingChartSegment(
                            id: "\(item.task.id)-\(segIndex)",
                            color: item.color,
                            points: currentPoints
                        ))
                        segIndex += 1
                        currentPoints = []
                    }
                    lastValidTime = nil
                    continue
                }

                if let prev = lastValidTime, pt.time.timeIntervalSince(prev) > effectiveGap {
                    if !currentPoints.isEmpty {
                        segments.append(PingChartSegment(
                            id: "\(item.task.id)-\(segIndex)",
                            color: item.color,
                            points: currentPoints
                        ))
                        segIndex += 1
                        currentPoints = []
                    }
                }

                let ms = Double(pt.latencyMs)
                if ms > maxLatency { maxLatency = ms }
                currentPoints.append(PingChartPoint(
                    id: "\(item.task.id)-\(segIndex)-\(ptIdx)",
                    time: pt.time,
                    latencyMs: ms
                ))
                lastValidTime = pt.time
            }

            if !currentPoints.isEmpty {
                segments.append(PingChartSegment(
                    id: "\(item.task.id)-\(segIndex)",
                    color: item.color,
                    points: currentPoints
                ))
            }
        }

        let now = Date()
        let resolvedMin = minDate ?? now.addingTimeInterval(-3600)
        let resolvedMax = maxDate ?? now
        return (segments, resolvedMin, resolvedMax, maxLatency)
    }

    private func niceLatencyCeiling(for peak: Double) -> Double {
        let target = max(10.0, peak * 1.15)
        let steps: [Double] = [10, 20, 30, 40, 50, 60, 80, 100, 120, 150, 200, 250, 300, 400, 500, 600, 800, 1000, 1500, 2000]
        if let found = steps.first(where: { $0 >= target }) {
            return found
        }
        return ceil(target / 500.0) * 500.0
    }

    var body: some View {
        let data = buildChartData()
        if data.segments.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(secondaryTextColor)
                Text("当前时间段暂无有效延迟采样")
                    .font(.caption)
                    .foregroundStyle(secondaryTextColor)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
        } else {
            let ceiling = niceLatencyCeiling(for: data.maxLatency)
            let yMarks: [Double] = [ceiling * 0.25, ceiling * 0.5, ceiling * 0.75, ceiling]
            let xDomain: ClosedRange<Date> = data.minDate < data.maxDate
                ? data.minDate...data.maxDate
                : data.minDate...data.minDate.addingTimeInterval(60)
            let xTicks = NodeOverviewView.boundaryTicks(minDate: xDomain.lowerBound, maxDate: xDomain.upperBound)

            VStack(spacing: 4) {
                Chart {
                    RuleMark(y: .value("Base", 0))
                        .foregroundStyle(isDarkSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.07))
                        .lineStyle(StrokeStyle(lineWidth: 0.6))

                    ForEach(data.segments) { segment in
                        if segment.points.count == 1, let only = segment.points.first {
                            PointMark(
                                x: .value("Time", only.time),
                                y: .value("Latency", only.latencyMs)
                            )
                            .foregroundStyle(segment.color)
                            .symbolSize(16)
                        } else {
                            ForEach(segment.points) { pt in
                                LineMark(
                                    x: .value("Time", pt.time),
                                    y: .value("Latency", pt.latencyMs),
                                    series: .value("Segment", segment.id)
                                )
                                .foregroundStyle(segment.color)
                                .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                                .interpolationMethod(.linear)
                            }
                        }
                    }
                }
                .chartLegend(.hidden)
                .chartXScale(domain: xDomain)
                .chartYScale(domain: 0...(ceiling * 1.08))
                .chartYAxis {
                    AxisMarks(preset: .inset, position: .leading, values: yMarks) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                            .foregroundStyle(isDarkSurface ? Color.white.opacity(0.11) : Color.primary.opacity(0.09))
                        AxisValueLabel(verticalSpacing: 3) {
                            if let v = value.as(Double.self) {
                                Text("\(Int(v.rounded()))ms")
                                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(secondaryTextColor)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: xTicks) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                            .foregroundStyle(isDarkSurface ? Color.white.opacity(0.07) : Color.primary.opacity(0.06))
                    }
                }
                .chartPlotStyle { $0.clipped() }
                .transaction { $0.animation = nil }
                .frame(height: 156)

                ChartBoundaryAxisLabels(
                    ticks: xTicks,
                    range: range,
                    textColor: secondaryTextColor
                )
            }
        }
    }
}

// MARK: - Helper Subviews

private struct DetailOnlinePill: View {
    let isOnline: Bool
    let isDarkSurface: Bool

    var body: some View {
        let tint = isOnline ? Color(hex: "#34D399") : Color(hex: "#F87171")
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
            Text(isOnline ? "在线" : "离线")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(tint.opacity(isDarkSurface ? 0.18 : 0.12), in: Capsule())
    }
}

private struct MetricIconBadge: View {
    let systemName: String
    let tint: Color
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

private struct MetricProgressBar: View {
    let progress: Double
    let tint: Color
    let isDarkSurface: Bool
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(isDarkSurface ? Color.white.opacity(0.10) : Color.primary.opacity(0.08))
                Capsule()
                    .fill(tint)
                    .frame(width: max(height, geo.size.width * min(1, max(0, progress))))
            }
        }
        .frame(height: height)
    }
}

private struct LoadAverageTile: View {
    let label: String
    let value: Double
    let tint: Color
    let isDarkSurface: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isDarkSurface ? Color.white.opacity(0.58) : Color.secondary)
                    .lineLimit(1)
            }
            Text(String(format: "%.2f", value))
                .font(.system(size: 17, weight: .bold).monospacedDigit())
                .foregroundStyle(isDarkSurface ? Color.white : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            isDarkSurface ? Color.white.opacity(0.055) : Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }
}

private struct MetricCountTile: View {
    let count: Int
    let label: String
    let dotColor: Color
    let isDarkSurface: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isDarkSurface ? Color.white.opacity(0.62) : Color.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Text("\(count)")
                .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(isDarkSurface ? Color.white : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(
            isDarkSurface ? Color.white.opacity(0.055) : Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }
}

private struct SpeedHeroTile: View {
    let title: String
    let icon: String
    let value: String
    let tint: Color
    let isDarkSurface: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 22, height: 22)
                    .background(tint.opacity(0.16), in: Circle())
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isDarkSurface ? Color.white.opacity(0.62) : Color.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 21, weight: .bold).monospacedDigit())
                .foregroundStyle(isDarkSurface ? Color.white : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.66)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isDarkSurface ? Color.white.opacity(0.055) : Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }
}

private struct InfoSubPill: View {
    let icon: String
    let label: String
    let value: String
    var trailingNote: String? = nil
    var iconColor: Color = .blue
    var customIcon: AnyView? = nil
    var isDarkSurface: Bool = true
    var allowShrink: Bool = true

    var body: some View {
        HStack(spacing: 9) {
            if let customIcon {
                customIcon
                    .frame(width: 20)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isDarkSurface ? Color.white.opacity(0.58) : .secondary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(value)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isDarkSurface ? Color.white : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(allowShrink ? 0.7 : 0.92)
                        .allowsTightening(true)
                    if let trailingNote {
                        Spacer(minLength: 2)
                        Text(trailingNote)
                            .font(.system(size: 11))
                            .foregroundStyle(isDarkSurface ? Color.white.opacity(0.58) : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.68)
                            .allowsTightening(true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isDarkSurface ? Color.white.opacity(0.055) : Color(hex: "#F5F7FA"))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isDarkSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.05),
                            lineWidth: 0.7
                        )
                )
        )
    }
}

private struct SparklineView: View {
    let samples: [MetricSample]
    let color: Color
    let maxY: Double?

    private var xDomain: ClosedRange<Date> {
        let minDate = samples.first?.timestamp ?? Date()
        let maxDate = samples.last?.timestamp ?? minDate.addingTimeInterval(5)
        return minDate < maxDate ? minDate...maxDate : minDate...minDate.addingTimeInterval(5)
    }

    var body: some View {
        Chart(samples, id: \.timestamp) { s in
            AreaMark(
                x: .value("T", s.timestamp),
                yStart: .value("Zero", 0),
                yEnd: .value("V", max(0, s.value))
            )
            .foregroundStyle(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.0)], startPoint: .top, endPoint: .bottom))
            .interpolationMethod(.linear)
            LineMark(
                x: .value("T", s.timestamp),
                y: .value("V", max(0, s.value))
            )
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.linear)
        }
        .chartXScale(domain: xDomain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartPlotStyle { $0.clipped() }
        .transaction { $0.animation = nil }
        .if(maxY != nil) { view in
            view.chartYScale(domain: 0...(maxY ?? 100))
        }
    }
}

private struct DualSparklineView: View {
    let samples: [MetricSample]
    let primaryColor: Color
    let secondaryColor: Color
    let maxY: Double

    private var xDomain: ClosedRange<Date> {
        let minDate = samples.first?.timestamp ?? Date()
        let maxDate = samples.last?.timestamp ?? minDate.addingTimeInterval(5)
        return minDate < maxDate ? minDate...maxDate : minDate...minDate.addingTimeInterval(5)
    }

    var body: some View {
        Chart {
            ForEach(samples, id: \.timestamp) { s in
                LineMark(x: .value("T", s.timestamp), y: .value("P", max(0, s.value)), series: .value("S", "1"))
                    .foregroundStyle(primaryColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)
                if let sec = s.secondaryValue {
                    LineMark(x: .value("T", s.timestamp), y: .value("S", max(0, sec)), series: .value("S", "2"))
                        .foregroundStyle(secondaryColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.linear)
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: xDomain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...maxY)
        .chartPlotStyle { $0.clipped() }
        .transaction { $0.animation = nil }
    }
}

private struct TriSparklineView: View {
    let samples: [MetricSample]
    let primaryColor: Color
    let secondaryColor: Color
    let tertiaryColor: Color

    private var xDomain: ClosedRange<Date> {
        let minDate = samples.first?.timestamp ?? Date()
        let maxDate = samples.last?.timestamp ?? minDate.addingTimeInterval(5)
        return minDate < maxDate ? minDate...maxDate : minDate...minDate.addingTimeInterval(5)
    }

    var body: some View {
        Chart {
            ForEach(samples, id: \.timestamp) { s in
                LineMark(x: .value("T", s.timestamp), y: .value("V1", max(0, s.value)), series: .value("S", "TCP"))
                    .foregroundStyle(primaryColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)
                if let sec = s.secondaryValue {
                    LineMark(x: .value("T", s.timestamp), y: .value("V2", max(0, sec)), series: .value("S", "UDP"))
                        .foregroundStyle(secondaryColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.linear)
                }
                if let ter = s.tertiaryValue {
                    LineMark(x: .value("T", s.timestamp), y: .value("V3", max(0, ter)), series: .value("S", "Proc"))
                        .foregroundStyle(tertiaryColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.linear)
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: xDomain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartPlotStyle { $0.clipped() }
        .transaction { $0.animation = nil }
    }
}

private struct NodeDetailCardSurface: ViewModifier {
    var cornerRadius: CGFloat = 22
    var isDarkSurface: Bool
    var isGlass: Bool

    func body(content: Content) -> some View {
        if isDarkSurface {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "#162134"), Color(hex: "#0D1524")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.085), lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
                )
        } else {
            content
                .serverMonitoCard(cornerRadius: cornerRadius, isGlass: isGlass)
        }
    }
}

private extension View {
    func nodeDetailCard(cornerRadius: CGFloat = 22, isDarkSurface: Bool, isGlass: Bool) -> some View {
        modifier(NodeDetailCardSurface(cornerRadius: cornerRadius, isDarkSurface: isDarkSurface, isGlass: isGlass))
    }

    @ViewBuilder
    func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}

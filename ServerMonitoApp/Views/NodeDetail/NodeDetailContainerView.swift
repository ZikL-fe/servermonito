import SwiftUI

enum NodeDetailTab: String, CaseIterable, Identifiable {
    case overview
    case files
    case terminal
    case docker
    case config

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .files: return "文件"
        case .terminal: return "终端"
        case .docker: return "容器"
        case .config: return "配置"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "desktopcomputer"
        case .files: return "folder"
        case .terminal: return "rectangle.on.rectangle"
        case .docker: return "cube"
        case .config: return "gearshape"
        }
    }
}

struct NodeDetailContainerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let initialNode: ServerNode
    @State private var selectedTab: NodeDetailTab = .overview
    @State private var visitedTabs: Set<NodeDetailTab> = [.overview]
    @State private var selectedTimeRange: MetricTimeRange = .realtime
    @State private var detailSupplement: ServerNode?
    @State private var isLoadingDetail: Bool = false
    @State private var isRefreshing: Bool = false

    private var liveNode: ServerNode {
        appState.latestNode(for: initialNode)
    }

    private var node: ServerNode {
        if let found = appState.nodesByPanel[initialNode.panelId]?.first(where: { $0.id == initialNode.id }) {
            return found
        }
        return detailSupplement ?? liveNode
    }

    var body: some View {
        ZStack {
            overviewTabContent
                .opacity(selectedTab == .overview ? 1 : 0)
                .allowsHitTesting(selectedTab == .overview)
                .accessibilityHidden(selectedTab != .overview)

            if visitedTabs.contains(.files) {
                VStack(spacing: 0) {
                    topHeaderBar
                    RemoteFilesView(node: node)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .opacity(selectedTab == .files ? 1 : 0)
                .allowsHitTesting(selectedTab == .files)
                .accessibilityHidden(selectedTab != .files)
            }

            if visitedTabs.contains(.terminal) {
                VStack(spacing: 0) {
                    topHeaderBar
                    RemoteTerminalView(node: node)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .opacity(selectedTab == .terminal ? 1 : 0)
                .allowsHitTesting(selectedTab == .terminal)
                .accessibilityHidden(selectedTab != .terminal)
            }

            if visitedTabs.contains(.docker) {
                VStack(spacing: 0) {
                    topHeaderBar
                    DockerManagerView(node: node, isEmbeddedInTab: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .opacity(selectedTab == .docker ? 1 : 0)
                .allowsHitTesting(selectedTab == .docker)
                .accessibilityHidden(selectedTab != .docker)
            }

            if visitedTabs.contains(.config) {
                VStack(spacing: 0) {
                    topHeaderBar
                    NodeConfigView(node: node)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .opacity(selectedTab == .config ? 1 : 0)
                .allowsHitTesting(selectedTab == .config)
                .accessibilityHidden(selectedTab != .config)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            detailBottomTabBar
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .enableInteractivePopGesture()
        .sensoryFeedback(.selection, trigger: selectedTab)
        .animation(.easeInOut(duration: 0.22), value: selectedTab)
        .onChange(of: selectedTab) { _, nextTab in
            visitedTabs.insert(nextTab)
        }
        .task(id: initialNode.id) {
            await loadDetail(showLoading: node.pingTasks.isEmpty, seedHistories: true)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { break }
                guard selectedTab == .overview, selectedTimeRange == .realtime else {
                    continue
                }
                await loadDetail(showLoading: false, seedHistories: false)
            }
        }
    }

    private var detailBottomTabBar: some View {
        VStack(spacing: 0) {
            Divider()
                .opacity(0.45)
            HStack(spacing: 0) {
                ForEach(NodeDetailTab.allCases) { tab in
                    let isSelected = selectedTab == tab
                    Button {
                        if selectedTab != tab {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                selectedTab = tab
                            }
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                                .frame(height: 22)
                            Text(tab.title)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 7)
                        .padding(.bottom, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ServerMonitoPressStyle())
                }
            }
        }
        .background(.ultraThinMaterial)
    }

    private var overviewTabContent: some View {
        ZStack(alignment: .top) {
            NodeOverviewView(
                node: node,
                selectedRange: $selectedTimeRange,
                isLoadingDetail: isLoadingDetail,
                isVisible: selectedTab == .overview,
                topInsetPadding: 54,
                onRefresh: {
                    await refreshAllDetail()
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            topHeaderBar
                .background(
                    LinearGradient(
                        colors: [
                            Color.serverMonitoCanvasBackground.opacity(0.95),
                            Color.serverMonitoCanvasBackground.opacity(0.78),
                            Color.serverMonitoCanvasBackground.opacity(0.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea(edges: .top)
                )
        }
    }

    private var topHeaderBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .serverMonitoGlassCircle()
            }
            .buttonStyle(ServerMonitoPressStyle())
            .fixedSize()

            Spacer(minLength: 8)

            HStack(spacing: 7) {
                if selectedTab != .overview {
                    RealFlagIconView(region: node.region, style: appState.appearance.flagStyle, size: 18)
                }
                Text(node.name)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 8)

            Color.clear
                .frame(width: 40, height: 40)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private func refreshAllDetail() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let currentRange = selectedTimeRange
        if currentRange == .realtime {
            await loadDetail(showLoading: false, seedHistories: true)
        } else {
            let targetNode = liveNode
            async let detailTask: Void = loadDetail(showLoading: false, seedHistories: false)
            async let historyTask = appState.loadNodeHistory(
                node: targetNode,
                range: currentRange,
                forceRefresh: true
            )
            _ = await (detailTask, historyTask)
        }
    }

    private func loadDetail(showLoading: Bool, seedHistories: Bool) async {
        guard let panel = appState.panels.first(where: { $0.id == initialNode.panelId }) else { return }
        if showLoading { isLoadingDetail = true }
        defer { if showLoading { isLoadingDetail = false } }

        let adapter = appState.adapter(for: panel)
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        if let fetched = try? await adapter.fetchNodeDetail(node: liveNode, secrets: secrets) {
            if seedHistories || detailSupplement == nil {
                detailSupplement = fetched
            }
            appState.applyDetailedNode(fetched, seedHistories: seedHistories)
        }
    }
}

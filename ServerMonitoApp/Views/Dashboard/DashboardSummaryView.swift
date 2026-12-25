import SwiftUI

/// The first piece of information on the dashboard should answer one question:
/// "Are my servers healthy right now?" Keep this surface compact and calm so the
/// node cards remain the focus of the screen.
struct DashboardSummaryView: View {
    @EnvironmentObject private var appState: AppState

    private var nodes: [ServerNode] { appState.allNodes }
    private var onlineCount: Int { nodes.filter(\.isOnline).count }
    private var offlineCount: Int { max(0, nodes.count - onlineCount) }

    private var statusTitle: String {
        guard !nodes.isEmpty else { return "等待服务器数据" }
        return offlineCount == 0 ? "全部运行正常" : "需要关注 \(offlineCount) 台服务器"
    }

    private var statusColor: Color {
        guard !nodes.isEmpty else { return .secondary }
        return offlineCount == 0 ? Color(hex: "#16A34A") : Color(hex: "#F59E0B")
    }

    private var lastUpdate: Date? {
        scopePanelIDs
            .compactMap { appState.lastDataUpdateAtByPanel[$0] }
            .max()
    }

    private var scopePanelIDs: [UUID] {
        appState.selectedPanelID.map { [$0] } ?? appState.visiblePanels.map(\.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("运行概览")
                        .font(.title3.weight(.bold))
                    Text(statusTitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(statusColor)
                        .contentTransition(.opacity)
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(onlineCount == nodes.count && !nodes.isEmpty ? "在线" : "监控中")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.055), in: Capsule())
            }

            HStack(spacing: 0) {
                summaryMetric(
                    title: "在线",
                    value: "\(onlineCount)",
                    detail: nodes.isEmpty ? "暂无节点" : "共 \(nodes.count) 台",
                    tint: Color(hex: "#16A34A")
                )

                summaryDivider

                summaryMetric(
                    title: "下载",
                    value: Formatters.speedCompact(appState.totalDownloadBps),
                    detail: "当前速率",
                    tint: Color(hex: "#2563EB")
                )

                summaryDivider

                summaryMetric(
                    title: "上传",
                    value: Formatters.speedCompact(appState.totalUploadBps),
                    detail: "当前速率",
                    tint: Color(hex: "#0F766E")
                )
            }

            HStack(spacing: 6) {
                Image(systemName: lastUpdate == nil ? "clock" : "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let lastUpdate {
                    Text("最近更新")
                    Text(lastUpdate, style: .relative)
                        .monospacedDigit()
                } else {
                    Text("等待首次同步")
                }
                Spacer(minLength: 4)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .serverMonitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)
    }

    private var summaryDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1, height: 38)
            .padding(.horizontal, 10)
    }

    private func summaryMetric(title: String, value: String, detail: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .contentTransition(.numericText())
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

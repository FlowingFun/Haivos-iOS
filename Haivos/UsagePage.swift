import Charts
import SwiftUI

struct UsagePage: View {
    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var type
    @State private var report: TokenUsage?
    @State private var days = 30
    @State private var error = ""
    @State private var reload = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let report {
                    VStack(spacing: 16) {
                        Picker("时间范围", selection: $days) {
                            Text("7 天").tag(7)
                            Text("30 天").tag(30)
                            Text("一年").tag(365)
                        }
                        .pickerStyle(.segmented)
                        UsageTrend(period: days == 7 ? report.week : days == 30 ? report.month : report.year,
                                   days: days)
                    }
                    totals(report)
                } else if !error.isEmpty {
                    Notice(error)
                    Button("重试") { reload += 1 }.glassButton()
                } else {
                    ProgressView().padding(.vertical, 60)
                }
            }
            .frame(maxWidth: 620).frame(maxWidth: .infinity)
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .preference(key: HideWorkspaceTabs.self, value: true)
        .navigationTitle("模型用量").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: reload) {
            error = ""
            do {
                // One snapshot keeps the graph and lifetime rows in sync when changing periods.
                let value = try await session.api.call("/haivos/profile/token-usage?days=365")
                try Task.checkCancellation()
                report = try TokenUsage(value)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func totals(_ usage: TokenUsage) -> some View {
        PreferenceGroup(title: "累计用量") {
            metric("总计", usage.total.formatted() + " Token")
                .accessibilityIdentifier("usage-lifetime")
            Divider()
            metric("输入", usage.input.formatted())
            Divider()
            metric("输出", usage.output.formatted())
            if let cached = usage.cached {
                Divider()
                metric("缓存读取", cached.formatted())
            }
            Divider()
            metric("活跃天数", usage.activeDays.formatted() + " 天")
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        let stacked = type.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(title).fixedSize(horizontal: false, vertical: true)
            if !stacked { Spacer(minLength: 0) }
            Text(verbatim: value).monospacedDigit().foregroundStyle(.secondary)
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.body).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct UsageTrend: View {
    let period: TokenUsage.Period
    let days: Int
    @AppStorage("accent") private var accent = "默认"
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        PreferenceGroup(title: "") {
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) { amount }
                    VStack(alignment: .leading, spacing: 2) { amount }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("所选时段用量")
                .accessibilityValue(period.total.formatted() + " Token")
                .accessibilityIdentifier("usage-period-\(days)")
                Text(verbatim: period.dates)
                    .font(.subheadline).foregroundStyle(.secondary).padding(.top, 4)
                if period.total > 0 {
                    chart.padding(.top, 22)
                } else {
                    Text("这段时间暂无用量").font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 136)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 18)
        }
    }

    @ViewBuilder private var amount: some View {
        Text(verbatim: period.total.formatted()).font(.largeTitle.bold()).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
        Text("Token").font(.headline).foregroundStyle(.secondary)
    }

    private var axisDates: [String] {
        let bars = period.bars
        let last = bars.count - 1
        guard last >= 3 else { return bars.map(\.id) }
        let steps = type.isAccessibilitySize ? 2 : 3
        return (0...steps).map { bars[$0 * last / steps].id }
    }

    private var chart: some View {
        Chart(period.bars) { bar in
            BarMark(x: .value("日期", bar.id), y: .value("用量", bar.tokens), width: .ratio(0.66))
                .foregroundStyle(Palette.color(accent)).cornerRadius(3)
                .accessibilityLabel(Text(verbatim: bar.id)).accessibilityValue(Text(verbatim: bar.tokens.formatted() + " Token"))
        }
        .chartXAxis {
            AxisMarks(values: axisDates) { value in
                if let key = value.as(String.self), let bar = period.bars.first(where: { $0.id == key }) {
                    AxisValueLabel { Text(verbatim: bar.label).font(.caption) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                if let n = value.as(Int.self) {
                    AxisValueLabel { Text(n.formatted(.number.notation(.compactName))).font(.caption) }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: type.isAccessibilitySize ? 192 : 160)
    }
}

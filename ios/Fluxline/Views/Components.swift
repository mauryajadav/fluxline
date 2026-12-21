import Charts
import SwiftUI

extension Color {
    #if os(iOS)
        static let coral = Color(
            uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 1, green: 0.56, blue: 0.42, alpha: 1)
                    : UIColor(red: 0.77, green: 0.27, blue: 0.12, alpha: 1)
            })
    #else
        static let coral = Color.orange
    #endif
    static let tones: [Color] = [
        .flux, .mintInk, .coral, .blue, .pink, .orange, .purple, .teal, .indigo, .cyan, .brown,
    ]
}
func categoryIcon(_ name: String) -> String {
    let icons = [
        "Housing": "house.fill", "Groceries": "basket.fill", "Dining": "fork.knife", "Transport": "car.fill",
        "Entertainment": "popcorn.fill", "Travel": "airplane", "Utilities": "bolt.fill", "Health": "heart.fill",
        "Education": "book.fill", "Shopping": "bag.fill", "Social": "person.2.fill", "Insurance": "shield.fill",
        "Subscriptions": "repeat", "Fees": "receipt.fill", "Personal care": "sparkles",
        "Taxes": "building.columns.fill",
        "Gifts & donations": "gift.fill", "Loan payments": "banknote", "Rewards": "star.fill",
        "Transfer": "arrow.left.arrow.right",
        "Card payment": "creditcard.fill", "Uncategorized": "flag.fill", "Paycheck": "briefcase.fill",
    ]
    return icons[name] ?? (Rule.income.contains(name) ? "arrow.down.left" : "square.grid.2x2.fill")
}
struct Glyph: View {
    let icon: String
    var tint: Color = .flux
    var size: CGFloat = 36
    var body: some View {
        Image(systemName: icon).font(.system(size: size * 0.43, weight: .semibold))
            .foregroundStyle(tint).frame(width: size, height: size).background(tint.opacity(0.13), in: .circle)
            .accessibilityHidden(true)
    }
}
struct CategoryGlyph: View {
    let name: String
    var body: some View {
        let i = Rule.spending.firstIndex(of: name) ?? 1
        Glyph(icon: categoryIcon(name), tint: Color.tones[i % Color.tones.count])
    }
}
struct Panel<Content: View>: View {
    let title, icon: String
    @ViewBuilder let content: () -> Content
    init(_ title: String, _ icon: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label {
                Text(title).foregroundStyle(.primary)
            } icon: {
                Image(systemName: icon).foregroundStyle(Color.flux)
            }
            .font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }.panel()
    }
}
struct Tile: View {
    let name, value, icon: String
    var tint: Color = .flux
    var caption: String = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(name, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(tint)
            Text(value).font(.system(.title3, design: .rounded).bold()).monospacedDigit().lineLimit(1)
                .minimumScaleFactor(0.55)
            if !caption.isEmpty {
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.65)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }
}
struct CardScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) { content() }.padding(.horizontal, 16).padding(.bottom, 32)
        }.background(Color.canvas)
    }
}
struct RowLink: View {
    let row: Entry
    var body: some View {
        NavigationLink {
            TransactionDetail(row: row)
        } label: {
            EntryLine(row: row)
        }.buttonStyle(.plain)
    }
}
struct Drill: View {
    let title: String
    let rows: [Entry]
    @EnvironmentObject var session: Session
    var body: some View {
        let byID = Dictionary(uniqueKeysWithValues: (session.data?.transactions ?? []).map { ($0.id, $0) })
        List {
            ForEach(rows) { item in RowLink(row: byID[item.id] ?? item) }
        }.navigationTitle(title).overlay {
            if rows.isEmpty { ContentUnavailableView("No activity", systemImage: "tray") }
        }
    }
}
struct Ranked: View {
    let rows: [Entry]
    let key: (Entry) -> String
    var label: (String) -> String = { $0 }
    var net = false
    var limit = 12
    private struct Bucket: Identifiable {
        let id: String
        let rows: [Entry]
        let amount: Int64
    }
    private var groups: [Bucket] {
        Dictionary(grouping: rows, by: key).map { k, items in
            Bucket(id: k, rows: items, amount: items.reduce(0) { $0 + (net ? -$1.amount : abs($1.amount)) })
        }.sorted { abs($0.amount) > abs($1.amount) }
    }
    var body: some View {
        let buckets = groups
        if buckets.isEmpty { Text("No posted activity").foregroundStyle(.secondary) }
        ForEach(Array(buckets.prefix(limit).enumerated()), id: \.element.id) { i, g in
            NavigationLink {
                Drill(title: label(g.id), rows: g.rows)
            } label: {
                VStack(spacing: 6) {
                    HStack {
                        Text(label(g.id)).lineLimit(2)
                        Text("\(g.rows.count)").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Text(money(g.amount)).monospacedDigit().fontWeight(.medium).lineLimit(1).minimumScaleFactor(
                            0.75
                        ).layoutPriority(1)
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                    ProgressView(value: Double(abs(g.amount)), total: Double(max(1, abs(buckets[0].amount))))
                        .tint(g.amount < 0 ? .mintInk : Color.tones[i % Color.tones.count])
                }.font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}

struct PlotValue: Identifiable {
    let id, label: String
    let values: [Double?]
    var rows: [Entry]?
    init(_ id: String, _ label: String, _ values: [Double?], _ rows: [Entry]? = nil) {
        self.id = id
        self.label = label
        self.values = values
        self.rows = rows
    }
}
func percent(_ fraction: Double?) -> String {
    fraction.map { $0.formatted(.percent.precision(.fractionLength(1))) } ?? "—"
}
struct Plot: View {
    let points: [PlotValue]
    let series: [String]
    var ratios = false
    var inList = false
    @Environment(\.dynamicTypeSize) private var textSize
    var colors: [Color] = [.flux, .coral, .mintInk]
    @State private var selection: Int?
    @State private var pinned: Int?
    @State private var bars = false
    private func format(_ n: Double?) -> String {
        guard let n else { return "—" }
        return ratios ? percent(n) : n.formatted(.currency(code: "USD"))
    }
    private var axisInset: CGFloat {
        textSize.isAccessibilitySize ? 42 : points.contains { $0.label.count > 4 } ? 30 : 20
    }
    private var ticks: [Int] {
        let end = max(0, points.count - 1)
        let wide = points.contains { $0.label.count > 4 }
        let intervals = min(end, textSize.isAccessibilitySize ? 1 : wide || textSize >= .xxLarge ? 2 : 3)
        if intervals == 0 { return [0] }
        return (0...intervals).map { Int((Double($0 * end) / Double(intervals)).rounded()) }
    }
    var body: some View {
        if !points.contains(where: { $0.values.contains(where: { $0 != nil }) }) {
            Text("No observations for this range").font(.subheadline).foregroundStyle(.secondary)
        } else {
            let index = min(max(0, selection ?? pinned ?? (points.count - 1)), points.count - 1)
            let point = points[index]
            let layout =
                textSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 6))
            HStack(alignment: .top) {
                layout {
                    ForEach(series.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Circle().fill(colors[i % colors.count]).frame(width: 7, height: 7)
                                Text(series[i]).lineLimit(2).foregroundStyle(.secondary)
                            }.font(.caption)
                            Text(format(point.values[i])).font(.subheadline.bold().monospacedDigit())
                                .lineLimit(1).minimumScaleFactor(0.55).contentTransition(.numericText())
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Button {
                    bars.toggle()
                } label: {
                    Image(systemName: bars ? "chart.xyaxis.line" : "chart.bar.fill").frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }.accessibilityLabel(bars ? "Use lines" : "Use bars").buttonStyle(.borderless)
            }
            graph(index)
                .chartXAxis {
                    AxisMarks(values: ticks) { v in
                        if let i = v.as(Int.self), points.indices.contains(i) {
                            AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
                                Text(points[i].label).font(.caption2)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        if let n = v.as(Double.self) {
                            AxisValueLabel(
                                ratios
                                    ? n.formatted(.percent.precision(.fractionLength(0)))
                                    : n.formatted(.number.notation(.compactName)))
                        }
                    }
                }
                .chartXScale(
                    domain: points.count > 1 ? 0...(points.count - 1) : -1...1,
                    range: .plotDimension(startPadding: axisInset, endPadding: axisInset)
                )
                .chartXSelection(value: $selection).chartLegend(.hidden).frame(height: 178)
                .sensoryFeedback(.selection, trigger: index)
                .onChange(of: selection) { _, value in if let value { pinned = value } }
                .onChange(of: series) { _, _ in pinned = nil }
                .onChange(of: points.last?.id) { _, _ in pinned = nil }
                .onChange(of: points.count) { _, _ in pinned = nil }
            if let rows = point.rows {
                NavigationLink {
                    Drill(title: point.id, rows: rows)
                } label: {
                    HStack {
                        Text(point.id)
                        Spacer()
                        Text("\(rows.count) entries")
                        if !inList { Image(systemName: "chevron.right") }
                    }
                    .font(.caption.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Color.flux)
            } else {
                Text(point.id).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    // Separate runs so missing observations leave a gap instead of an invented trend.
    private func segments(for i: Int) -> [String] {
        var run = 0
        return points.map {
            if $0.values[i] == nil { run += 1 }
            return series[i] + "-" + String(run)
        }
    }
    private func graph(_ index: Int) -> some View {
        Chart {
            ForEach(series.indices, id: \.self) { i in
                let tint = colors[i % colors.count]
                let runs = segments(for: i)
                ForEach(points.indices, id: \.self) { j in
                    if let n = points[j].values[i] {
                        if bars {
                            BarMark(x: .value("Period", j), y: .value("Value", n))
                                .position(by: .value("Metric", series[i])).foregroundStyle(tint.gradient)
                                .cornerRadius(3)
                        } else {
                            if series.count == 1 {
                                AreaMark(
                                    x: .value("Period", j), y: .value("Value", n), series: .value("Run", runs[j]),
                                    stacking: .unstacked
                                )
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [tint.opacity(0.24), tint.opacity(0.01)], startPoint: .top,
                                        endPoint: .bottom))
                            }
                            LineMark(
                                x: .value("Period", j), y: .value("Value", n), series: .value("Run", runs[j])
                            )
                            .foregroundStyle(tint).lineStyle(
                                StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            if j == index || points.count < 15
                                || (j == 0 || points[j - 1].values[i] == nil)
                                    && (j == points.count - 1 || points[j + 1].values[i] == nil)
                            {
                                PointMark(x: .value("Period", j), y: .value("Value", n)).symbolSize(
                                    j == index ? 48 : 15
                                ).foregroundStyle(tint)
                            }
                        }
                    }
                }
            }
            if selection != nil {
                RuleMark(x: .value("Period", index)).foregroundStyle(.secondary.opacity(0.45)).lineStyle(
                    StrokeStyle(dash: [4, 4]))
            }
        }
    }
}
extension Array where Element == Slice {
    var cashPoints: [PlotValue] {
        map { s in
            PlotValue(
                s.range, s.label, s.known ? [dollars(s.stats.income), dollars(s.stats.spend)] : [nil, nil],
                s.rows.matching("net"))
        }
    }
}

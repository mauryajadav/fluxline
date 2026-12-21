import Charts
import SwiftUI

struct IncomeAllocationView: View {
    let slice: Slice
    private let flow: IncomeAllocation
    @Environment(\.dynamicTypeSize) private var size

    init(slice: Slice) {
        self.slice = slice
        flow = IncomeAllocation(slice.stats)
    }

    private func tint(_ part: IncomeAllocation.Part) -> Color {
        switch part.kind {
        case "net": return slice.stats.net < 0 ? .coral : .mintInk
        case "income": return .flux
        case "reward": return .orange
        default:
            let palette: [Color] = [.flux, .coral, .blue, .orange, .pink, .purple, .cyan, .brown, .indigo, .gray]
            let index = flow.uses.firstIndex { $0.id == part.id } ?? 0
            return palette[index % palette.count]
        }
    }

    var body: some View {
        Panel("Income allocation", "chart.pie.fill") {
            if flow.total == 0 {
                ContentUnavailableView(
                    "No cash flow", systemImage: "tray",
                    description: Text("Choose a period or account with posted USD income or spending."))
            } else {
                let net = slice.stats.net
                let headline = net < 0 ? "Shortfall" : net > 0 ? "Saved" : "Net cash flow"
                let diameter: CGFloat = size.isAccessibilitySize ? 218 : 188
                Chart(flow.uses) { part in
                    SectorMark(
                        angle: .value("Amount", dollars(part.amount)),
                        innerRadius: .ratio(0.74), angularInset: flow.uses.count == 1 ? 0 : 1
                    )
                    .cornerRadius(3)
                    .foregroundStyle(tint(part))
                    .accessibilityLabel(part.label)
                    .accessibilityValue(money(part.amount))
                }
                .frame(height: diameter)
                .overlay {
                    NavigationLink {
                        Drill(title: "Net cash flow", rows: slice.rows.matching("net"))
                    } label: {
                        VStack(spacing: 3) {
                            Text(headline).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            Text(money(abs(net))).font(.system(.title3, design: .rounded).bold())
                                .monospacedDigit().foregroundStyle(net < 0 ? Color.coral : .primary)
                        }
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(width: diameter * 0.65, height: diameter * 0.5)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Show cash flow transactions")
                }
                if net < 0 {
                    Text("Spending and reversals exceeded available funds by " + money(-net) + ".")
                        .font(.subheadline)
                }
                items("Where it went", flow.uses, percentages: true)
                Divider()
                items("Cash sources", flow.sources, percentages: false)
                Text(
                    "Shares use all sources, including any shortfall. Refunds reduce spending in their category. Excess refunds appear as credits."
                )
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func items(_ title: String, _ parts: [IncomeAllocation.Part], percentages: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LabeledContent(title, value: money(flow.total))
                .font(.subheadline.weight(.semibold)).padding(.bottom, 4)
            ForEach(parts) { part in
                NavigationLink {
                    Drill(title: part.label, rows: part.entries(in: slice.rows))
                } label: {
                    HStack(spacing: 9) {
                        Circle().fill(tint(part)).frame(width: 10, height: 10)
                        let layout =
                            size.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                            : AnyLayout(HStackLayout(spacing: 8))
                        layout {
                            Text(part.label).frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            if percentages {
                                Text(percent(Double(part.amount) / Double(flow.total)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(money(part.amount)).fontWeight(.medium).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
                        }
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                    }
                    .font(.subheadline).padding(.vertical, 5).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}

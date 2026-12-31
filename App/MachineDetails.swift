import FleetCore
import SwiftUI

/// Under the panel's large card, in its text sizes: the figures, then the open agents by name, each with the time on its task.
struct MachineDetails: View {
    let machine: Machine
    /// A longer list scrolls inside this height.
    let listHeight: CGFloat
    /// A picture cannot be drawn of a view that scrolls, so the screenshots show the list's start.
    var scrolls = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            ForEach(machine.figures, id: \.label) { label, value in
                HStack {
                    Text(label).font(CardSize.large.label).fontWeight(.medium).foregroundStyle(quiet)
                    Spacer(minLength: PanelLayout.detailGap)
                    Text(value).font(CardSize.large.figure).fontWeight(.semibold).monospacedDigit()
                }
                .frame(height: PanelLayout.row)
                .accessibilityElement(children: .combine)
            }
            if let agents = machine.agents {
                let none = Agent(name: agents == 0 ? "None open" : "Names not known")
                list(machine.agentList.map { $0.isEmpty ? [none] : $0 } ?? [none]).padding(.top, machine.figures.isEmpty ? 0 : PanelLayout.detailGap)
            }
        }
        .lineLimit(1)
        .foregroundStyle(scheme.strong)
        .grey(!machine.online)
        .padding(.horizontal, PanelLayout.margin)
        .frame(width: PanelLayout.large.width, alignment: .top)
    }

    private var quiet: Color { scheme.strong.opacity(scheme.quiet) }

    @ViewBuilder private func list(_ lines: [Agent]) -> some View {
        let rows = VStack(spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                HStack(spacing: 8) {
                    AgentIcon().foregroundStyle(quiet).accessibilityHidden(true)
                    Text(lines[index].name).font(CardSize.large.label).fontWeight(.medium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let time = lines[index].timeText, let spoken = lines[index].spokenTime {
                        // At its full width, so only the name is cut.
                        Text(time).font(CardSize.large.label).fontWeight(.medium).monospacedDigit().foregroundStyle(quiet)
                            .fixedSize().accessibilityLabel(spoken)
                    }
                }
                .frame(height: PanelLayout.row)
                .accessibilityElement(children: .combine)
            }
        }
        if CGFloat(lines.count) * PanelLayout.row <= listHeight {
            rows
        } else {
            Group {
                if scrolls {
                    // The space lets the last name scroll out of the fade.
                    ScrollView { rows.padding(.bottom, PanelLayout.row) }
                } else {
                    rows.frame(height: listHeight, alignment: .top)
                }
            }
            .frame(height: listHeight)
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: PanelLayout.row)
                }
            }
        }
    }
}

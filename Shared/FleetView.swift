import FleetCore
import SwiftUI

/// Everything inside the widget: the machines side by side, or a message while there is no snapshot.
struct FleetView: View {
    let snapshot: Snapshot?

    var body: some View {
        if let snapshot {
            HStack(spacing: 24) {
                // A medium widget has room for two cards.
                ForEach(snapshot.machines.prefix(2), id: \.name) { MachineCard(machine: $0) }
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "laptopcomputer").font(.title2).foregroundStyle(.secondary)
                Text("No readings yet").font(.headline)
                Text("Open Fleet Widget to start.").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        }
    }
}

/// One machine: symbol, online dot, name, RAM and running agents.
struct MachineCard: View {
    let machine: Machine

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Image(systemName: machine.kind == .laptop ? "laptopcomputer" : "desktopcomputer")
                    .font(.system(size: 26, weight: .light))
                    .frame(height: 28) // the symbols differ in height, the names must line up
                Spacer()
                Circle().fill(machine.online ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                    .frame(width: 9, height: 9)
            }
            Spacer(minLength: 4)
            Text(machine.name).font(.headline).lineLimit(1)
            Spacer(minLength: 4)
            VStack(spacing: 5) {
                if let ram = machine.ram {
                    row("RAM", "\(ram.percent)%", detail: ram.amounts)
                    bar(Double(ram.percent) / 100)
                }
                if let agents = machine.agents {
                    row("Agents", "\(agents)")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(machine.sentence)
    }

    /// The detail is the quieter text before the value, in the smallest size macOS uses (10 pt).
    private func row(_ label: String, _ value: String, detail: String? = nil) -> some View {
        // The gaps are small so that "128 / 128 GB" and "100%" fit when two cards share the widget.
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 5)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .padding(.trailing, 5)
            }
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .lineLimit(1)
        .font(.callout)
    }

    private func bar(_ fraction: Double) -> some View {
        Capsule().fill(.quaternary)
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(.primary).frame(width: $0.size.width * fraction) }
            }
            .clipShape(.capsule)
            .frame(height: 5)
    }
}

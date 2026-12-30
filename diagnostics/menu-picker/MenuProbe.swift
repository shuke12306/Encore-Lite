import Foundation
import SwiftUI

// Synthetic data only. The long strings require out-of-line storage.
private enum Destination: Hashable {
    case workstation(id: String, name: String)
    case cloud
}

private struct Choice: Identifiable {
    let id: String
    let title: String
    let detail: String?
    let destination: Destination

    static let samples = [
        Choice(id: "local", title: "Studio", detail: "Local device",
               destination: .workstation(id: "sample-device-00000001", name: "Synthetic studio workstation")),
        Choice(id: "remote", title: "Cloud", detail: nil, destination: .cloud)
    ]
}

#if CHECK_COPIES
// This checks the model on the build host. Only the app tests menu presentation.
@main
struct CopyChecks {
    @inline(never)
    private static func copy<T>(_ value: T) -> T {
        let slot = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer {
            slot.deinitialize(count: 1)
            slot.deallocate()
        }
        withUnsafePointer(to: value) { slot.initialize(from: $0, count: 1) }
        return slot.pointee
    }

    static func main() {
        let values: [Destination?] = [nil, .cloud, Choice.samples[0].destination]
        for index in 0..<3000 {
            let value = values[index % values.count]
            let pair = copy((value, index.isMultiple(of: 2)))
            precondition(pair.0 == value && pair.1 == index.isMultiple(of: 2))
            precondition(copy(value) == value)
        }
        print("Host copies passed for 3000 iterations. Bytes for enum and optional",
              MemoryLayout<Destination>.size, MemoryLayout<Destination?>.size)
    }
}
#else
private struct ProbeView: View {
    private let rows = Choice.samples
    private let experiments = [
        "A  String ID", "B  Enum", "C  Optional enum", "D  Two-line label",
        "E  Extra buttons", "F  Grouped buttons", "G  Static options", "H  Inline style"
    ]
    @State private var trial = 0
    @State private var key = Choice.samples[0].id
    @State private var required = Choice.samples[0].destination
    @State private var selected: Destination? = Choice.samples[0].destination
    @State private var actions = 0

    private var result: String {
        if trial == 0 { return key }
        let value: Destination? = trial == 1 ? required : selected
        switch value {
        case .some(.workstation): return "Studio"
        case .some(.cloud): return "Cloud"
        case .none: return "None"
        }
    }

    // Keep the optional tag on the label itself. Wrapping it in a custom row
    // moves the tag relative to ForEach and can change SwiftUI's picker behavior.
    private func option(_ row: Choice) -> some View {
        Label {
            Text(verbatim: row.title)
            if let detail = row.detail { Text(verbatim: detail) }
        } icon: {
            Image(systemName: "desktopcomputer")
        }
        .tag(Optional(row.destination))
    }

    private var options: some View {
        Picker("Destination", selection: $selected) {
            ForEach(rows) { row in option(row) }
        }
    }

    private var buttons: some View {
        ForEach(rows) { row in
            Button { actions += 1 } label: {
                Label(row.title, systemImage: "plus")
            }.disabled(row.id == "remote")
        }
    }

    @ViewBuilder private var menu: some View {
        switch trial {
        case 0:
            Menu {
                Picker("Destination", selection: $key) {
                    ForEach(rows) { row in Text(verbatim: row.title).tag(row.id) }
                }
            } label: { Text(verbatim: "A · Open") }
        case 1:
            Menu {
                Picker("Destination", selection: $required) {
                    ForEach(rows) { row in Text(verbatim: row.title).tag(row.destination) }
                }
            } label: { Text(verbatim: "B · Open") }
        case 2:
            Menu {
                Picker("Destination", selection: $selected) {
                    ForEach(rows) { row in Text(verbatim: row.title).tag(Optional(row.destination)) }
                }
            } label: { Text(verbatim: "C · Open") }
        case 3:
            Menu { options } label: { Text(verbatim: "D · Open") }
        case 4:
            Menu {
                options
                if !rows.isEmpty { buttons }
            } label: { Text(verbatim: "E · Open") }
        case 5:
            Menu {
                options
                if !rows.isEmpty { Section { buttons } }
            } label: { Text(verbatim: "F · Open") }
        case 6:
            Menu {
                Picker("Destination", selection: $selected) {
                    option(rows[0])
                    option(rows[1])
                }
            } label: { Text(verbatim: "G · Open") }
        default:
            Menu { options.pickerStyle(.inline) } label: { Text(verbatim: "H · Open") }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("Menu probe").font(.title)
                Text(Bundle.main.object(forInfoDictionaryKey: "MinimumOSVersion") as? String ?? "Unknown target")
                Text(experiments[trial]).bold()
                menu.id(trial).font(.title2)
                Text("Selected \(result) · Actions \(actions)")
                HStack {
                    Button("Reset") {
                        key = rows[0].id
                        required = rows[0].destination
                        selected = required
                        actions = 0
                    }
                    if trial >= 2 {
                        Button("Set to nil") { selected = nil }
                    }
                }
                Divider()
                ForEach(experiments.indices, id: \.self) { index in
                    Button(experiments[index]) { trial = index }
                }
            }.padding()
        }
    }
}

@main
struct MenuProbeApp: App {
    var body: some Scene {
        WindowGroup { ProbeView() }
    }
}
#endif

#if os(macOS)
import AppKit
import SwiftUI

// SwiftUI decides whether to read body. Count those reads, independently
// of the producer, the scheduler's decisions and the number of layout calls.
@MainActor private final class Reads {
    var sources = 0
    var values: [Int] = []
}

private enum Fixture {
    struct GridView: View {
        let value: Int
        let reads: Reads
        var body: some View {
            reads.values.append(value)
            return Text(String(value))
        }
    }

    struct SweeperView: View {
        var body: some View { EmptyView() }
    }

    // Give the fixture the same public shape on different Mac SDKs.
    // SwiftUI still installs a real navigation destination inside it.
    struct NavigationDestination<Grid: View, Destination: View>: View {
        let grid: Grid
        let destination: Destination
        var body: some View {
            grid.navigationDestination(for: Int.self) { _ in destination }
        }
    }
}

// Reproduce the original three-per-window limiter as a test-only control.
private struct PreviousFrame: View, Equatable {
    let revision: UInt
    let source: AnyView
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.revision == rhs.revision }
    var body: some View { source }
}

private struct PreviousRoute: View {
    let source: AnyView
    @StateObject private var pass = Pass()

    private final class Pass: ObservableObject {
        var revision: UInt = 0
        var count = 0
        @Published var replay = false

        @MainActor func next() -> UInt {
            count += 1
            if count == 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in
                    guard let self else { return }
                    let skipped = self.count > 3
                    self.count = 0
                    if skipped { self.replay.toggle() }
                }
            }
            if count <= 3 { revision &+= 1 }
            return revision
        }
    }

    var body: some View {
        PreviousFrame(revision: pass.next(), source: source).equatable()
    }
}

private enum Policy { case native, previous, current }

private struct SampleScreen: View {
    let value: Int
    let reads: Reads
    let policy: Policy

    var body: some View {
        reads.sources += 1
        let source = Fixture.NavigationDestination(grid: Fixture.GridView(value: value, reads: reads),
                                                   destination: Fixture.SweeperView())
        let route: AnyView
        switch policy {
        case .native: route = AnyView(source)
        case .previous: route = AnyView(PreviousRoute(source: AnyView(source)))
        case .current:
            guard let view = StorageClient.one.preview(source) else {
                fatalError("Storage benchmark: nested grid route did not match")
            }
            route = view
        }
        return NavigationStack { route }
    }
}

@MainActor
func checkRenderedGrid() {
    _ = NSApplication.shared
    let count = 512

    @MainActor func measure(_ policy: Policy) -> Int {
        let reads = Reads()
        @MainActor func screen(_ n: Int) -> SampleScreen { SampleScreen(value: n, reads: reads, policy: policy) }
        let host = NSHostingView(rootView: screen(0))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 560)
        @MainActor func layout() {
            host.layoutSubtreeIfNeeded()
            _ = host.fittingSize
        }
        @MainActor func settle() {
            for _ in 0..<6 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
                layout()
            }
        }
        layout()
        settle()
        reads.sources = 0
        reads.values.removeAll()
        // Each new source is laid out synchronously. Drain the main queue
        // only after the burst, without assigning another root for replay.
        for n in 1...count {
            host.rootView = screen(n)
            layout()
        }
        settle()
        print("Storage benchmark policy=\(policy) submitted=\(count) sources=\(reads.sources) rendered=\(reads.values.count) first=\(reads.values.first ?? -1) latest=\(reads.values.last ?? -1)")
        fflush(stdout)
        precondition(reads.sources >= count && reads.values.last == count, "Grid did not display the latest input")
        let completed = reads.values.count
        settle()
        precondition(reads.values.count == completed, "Grid kept rebuilding after inputs stopped")
        return completed
    }

    let native = measure(.native)
    let previous = measure(.previous)
    let current = measure(.current)
    precondition(current < previous && previous < native, "Expected fewer rendered grid bodies")
}
#endif

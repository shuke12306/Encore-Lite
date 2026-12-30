import SwiftUI

// Exercise the actual shim types on the build Mac with synthetic views and
// a deterministic clock. This does not require a device or a photo library.
private struct OtherGridView: View { var body: some View { EmptyView() } }
private struct GridView: View { var body: some View { EmptyView() } }
private struct SweeperView: View { var body: some View { EmptyView() } }
private struct DragSelectionViewModifier: View { var body: some View { EmptyView() } }
private struct NavigationDestination<Source, Destination>: View {
    var body: some View { EmptyView() }
}
private struct GestureLayer<G>: ViewModifier {
    func body(content: Content) -> some View { content }
}

@main
struct StorageGridTests {
    @MainActor static func main() {
        checkScope()
        checkBursts()
        checkVisibility()
        checkRenderedGrid()
        print("Storage grid checks passed")
    }

    @MainActor static func checkScope() {
        precondition(StorageClient(rawValue: "com.google.other") == nil)
        let one = StorageClient.one
        let photos = StorageClient.photos
        let preview = NavigationDestination<GridView, SweeperView>()
        let unrelated = NavigationDestination<GridView, EmptyView>()
        let otherSource = NavigationDestination<EmptyView, SweeperView>()
        for client in [one, photos] {
            precondition(client.preview(unrelated) == nil)
            precondition(client.preview(preview) != nil)
            precondition(client.preview(otherSource) == nil)
            precondition(client.preview(NavigationDestination<OtherGridView, SweeperView>()) == nil)
            precondition(client.preview(GridView()) == nil)
            precondition(client.preview(preview) != nil)
        }
        typealias Selection = SequenceGesture<LongPressGesture, DragGesture>
        let grid = DragSelectionViewModifier().modifier(GestureLayer<Selection>())
        let tap = DragSelectionViewModifier().modifier(GestureLayer<TapGesture>())
        let other = GridView().modifier(GestureLayer<Selection>())
        precondition(photos.grid(grid, observing: Range<Int>.self) != nil)
        precondition(photos.grid(tap, observing: Range<Int>.self) == nil)
        precondition(photos.grid(other, observing: Range<Int>.self) == nil)
        precondition(photos.grid(grid, observing: ClosedRange<Int>.self) == nil)
        precondition(one.grid(grid, observing: Range<Int>.self) == nil)
        print("Storage scope: matched routes in both clients, drag selection in Photos only")
    }

    static func checkBursts() {
        var gate = ViewUpdateGate()
        let window = ViewUpdateGate.interval
        var scheduled = 0
        var shown: [Int] = []
        var latest = 0
        func offer(_ value: Int, time: UInt64) {
            latest = value
            let previous = gate.revision
            if let deadline = gate.evaluate(at: time) {
                scheduled += 1
                precondition(deadline == window)
            }
            if previous != gate.revision { shown.append(latest) }
        }

        // The leading input is visible even if no more inputs arrive.
        offer(1, time: 0)
        precondition(shown == [1] && scheduled == 0)
        for n in 2...512 { offer(n, time: UInt64(n)) }
        precondition(shown == [1] && scheduled == 1)
        let ticket = gate.revision
        precondition(gate.wake(ticket))
        offer(latest, time: window)
        precondition(shown == [1, 512] && scheduled == 1)
        precondition(!gate.wake(ticket))
        // Updates exactly on or beyond the boundary never arm a timer.
        offer(513, time: 2 * window)
        offer(514, time: 5 * window)
        precondition(shown == [1, 512, 513, 514] && scheduled == 1)
        print("Storage burst: 512 inputs, 2 admitted revisions, 1 scheduled wake")
    }

    static func checkVisibility() {
        var gate = ViewUpdateGate()
        let window = ViewUpdateGate.interval
        precondition(!gate.appear())
        precondition(gate.evaluate(at: 0) == nil)
        let old = gate.revision
        precondition(gate.evaluate(at: 1) == window)
        gate.disappear()
        precondition(!gate.wake(old))
        for tick in 1...512 {
            precondition(gate.evaluate(at: UInt64(tick) * window) == nil)
        }
        precondition(gate.revision == old)
        precondition(gate.appear())
        precondition(!gate.appear())
        let now = 513 * window
        precondition(gate.evaluate(at: now) == nil)
        let fresh = gate.revision
        precondition(fresh != old)
        precondition(gate.evaluate(at: now + 1) == now + window)
        precondition(!gate.wake(old))
        precondition(gate.wake(fresh))
        gate.disappear()
        precondition(!gate.appear())
        print("Storage visibility: 512 covered inputs, no new revisions, stale wake ignored")
    }
}

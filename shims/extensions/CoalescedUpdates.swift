#if ENCORE_MOBILE && !ENCORE_IOS15
import SwiftUI
import Dispatch

// Admit the leading update immediately. A second update inside the window
// arms one trailing delivery. Until that delivery, later inputs only replace
// the source held by SwiftUI. No timer is needed for a single update.
struct ViewUpdateGate {
    static let interval: UInt64 = 16_000_000 // nanoseconds
    private(set) var revision: UInt = 0
    private var deadline: UInt64 = 0
    private var pending = false
    private var visible = true

    mutating func evaluate(at now: UInt64) -> UInt64? {
        guard visible else { pending = true; return nil }
        guard !pending else { return nil }
        if now < deadline {
            pending = true
            return deadline
        }
        revision &+= 1
        deadline = now + Self.interval
        return nil
    }

    // A callback from an earlier presentation must not consume the next
    // presentation's pending update. The next evaluation reads fresh input.
    mutating func wake(_ ticket: UInt) -> Bool {
        guard visible, pending, ticket == revision else { return false }
        pending = false
        deadline = 0
        return true
    }

    mutating func disappear() { visible = false }

    mutating func appear() -> Bool {
        guard !visible else { return false }
        visible = true
        deadline = 0
        return wake(revision)
    }
}

private struct UpdateFrame<Source: View>: View, Equatable {
    let revision: UInt
    let source: Source
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.revision == rhs.revision }
    var body: some View { source }
}

private final class UpdatePass: ObservableObject {
    private var refresh = ViewUpdateGate()
    @Published private var replay = false

    @MainActor func next() -> UInt {
        if let deadline = refresh.evaluate(at: DispatchTime.now().uptimeNanoseconds) {
            let ticket = refresh.revision
            DispatchQueue.main.asyncAfter(deadline: DispatchTime(uptimeNanoseconds: deadline)) { [weak self] in
                guard let self, self.refresh.wake(ticket) else { return }
                self.replay.toggle()
            }
        }
        return refresh.revision
    }

    @MainActor func appear() {
        if refresh.appear() { replay.toggle() }
    }

    @MainActor func disappear() { refresh.disappear() }
}

struct CoalescedUpdates<Source: View>: View {
    let source: Source
    @StateObject private var pass = UpdatePass()

    var body: some View {
        UpdateFrame(revision: pass.next(), source: source).equatable()
            .onAppear { pass.appear() }
            .onDisappear { pass.disappear() }
    }
}
#endif

import UIKit
import SwiftUI

// An anchor for one role wins over the one for all of them, whichever modifier comes first: a chat that keeps to its end
// (.bottom) but starts at the top while it is short (.top for .alignment). The two find each other through the scroll view.
#if ENCORE_MOBILE && !ENCORE_IOS15
@_silgen_name("encoreWindowFallbackOnly") private func preferTargetedUpdates() -> UInt32
private let rememberUserScroll = preferTargetedUpdates() != 0
#else
private let rememberUserScroll = false
#endif

private final class ScrollAnchorRoles {
    var userScrolled = false
    private static let key = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)
    var claimed: [ScrollAnchorRole] = []
    var general: (() -> Void)?
    static func of(_ scroll: UIScrollView) -> ScrollAnchorRoles {
        if let roles = objc_getAssociatedObject(scroll, key) as? ScrollAnchorRoles { return roles }
        let roles = ScrollAnchorRoles()
        objc_setAssociatedObject(scroll, key, roles, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return roles
    }
}

// A new anchor probe may arrive on an existing scroll view when older
// messages are prepended. That is not a new initial layout.
@MainActor func rememberTargetDrag(_ scroll: UIScrollView) {
    if rememberUserScroll && (scroll.isDragging || scroll.isDecelerating) {
        ScrollAnchorRoles.of(scroll).userScrolled = true
    }
}

// Sample the native scroll view after layout. Never replace the delegate,
// interrupt a gesture or undo an explicit programmatic scroll.
struct ScrollAnchorProbe: UIViewRepresentable {
    let anchor: UnitPoint?
    let role: ScrollAnchorRole?

    final class Coordinator {
        weak var source: UIScrollView?
        private var previous: CGRect?
        private var added = CGPoint.zero

        func reset() {
            if let source, added != .zero {
                var inset = source.contentInset
                inset.left -= added.x
                inset.top -= added.y
                source.contentInset = inset
            }
            added = .zero
            previous = nil
            source = nil
        }

        func apply(_ scroll: UIScrollView, anchor: UnitPoint?, role: ScrollAnchorRole?) {
            guard let anchor, anchor.x.isFinite, anchor.y.isFinite else { reset(); return }
            guard !scroll.bounds.isEmpty, !scroll.contentSize.equalTo(.zero),
                  !scroll.isTracking, !scroll.isDragging, !scroll.isDecelerating,
                  scroll.zoomScale == 1 else { return }
            let roles = ScrollAnchorRoles.of(scroll)
            if source !== scroll {
                reset()
                source = scroll
                if let role, !roles.claimed.contains(role) {
                    roles.claimed.append(role)
                    roles.general?()
                }
            }
            if role == nil { roles.general = { [weak self, weak scroll] in if let self, let scroll { self.previous = nil; self.apply(scroll, anchor: anchor, role: nil) } } }
            let isFor = { (wanted: ScrollAnchorRole) in role == wanted || role == nil && !roles.claimed.contains(wanted) }
            let rtl = scroll.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let x = min(1, max(0, rtl ? 1 - anchor.x : anchor.x))
            let y = min(1, max(0, anchor.y))
            let inset = scroll.adjustedContentInset
            let start = CGPoint(x: added.x - inset.left, y: added.y - inset.top)
            let dx = scroll.contentSize.width + inset.right - scroll.bounds.width - start.x
            let dy = scroll.contentSize.height + inset.bottom - scroll.bounds.height - start.y
            let range = CGRect(origin: start, size: CGSize(width: max(0, dx), height: max(0, dy)))
            let old = previous
            previous = range
            let offset = scroll.contentOffset
            // When the content fits, the extra leading inset represents
            // the unused space before the requested alignment point.
            let extra = isFor(.alignment)
                ? CGPoint(x: max(0, -dx) * x, y: max(0, -dy) * y) : .zero
            let prior = added
            if extra != prior {
                var raw = scroll.contentInset
                raw.left += extra.x - prior.x
                raw.top += extra.y - prior.y
                added = extra
                scroll.contentInset = raw
            }
            guard old != range || extra != prior else { return }
            func position(_ current: CGFloat, _ fraction: CGFloat, _ origin: CGFloat,
                          _ span: CGFloat, _ before: CGFloat?, _ length: CGFloat?,
                          _ padding: CGFloat, _ priorPadding: CGFloat) -> CGFloat {
                if padding > 0 || priorPadding > 0 && span == 0 { return origin - padding }
                if let before, let length {
                    guard isFor(.sizeChanges),
                          abs(current - (before + length * fraction - priorPadding)) < 1 else {
                        return current
                    }
                } else {
                    guard isFor(.initialOffset),
                          abs(current - origin) < 1 || abs(current - origin - span) < 1 else {
                        return current
                    }
                }
                return origin + span * fraction
            }
            let target = CGPoint(
                x: position(offset.x, x, start.x, range.width, old?.minX, old?.width, extra.x, prior.x),
                y: position(offset.y, y, start.y, range.height, old?.minY, old?.height, extra.y, prior.y))
            if old == nil && roles.userScrolled && y == 1 && range.height > scroll.bounds.height &&
                target.y - offset.y > scroll.bounds.height * 0.5 {
                #if ENCORE_AG_PERF
                AGMetric.preventedResets.count()
                #endif
                return
            }
            if scroll.contentOffset != target {
                #if ENCORE_AG_PERF
                AGMetric.anchorMoves.count()
                if old == nil { AGMetric.anchorInitial.count() }
                if y == 1 { AGMetric.anchorBottom.count() }
                #endif
                scroll.setContentOffset(target, animated: false)
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> ScrollProbe {
        let probe = ScrollProbe()
        probe.isSetting = true
        probe.tracksOffset = false
        probe.isUserInteractionEnabled = false
        return probe
    }
    func updateUIView(_ view: ScrollProbe, context: Context) {
        let state = context.coordinator
        view.handle = { [anchor, role] scroll in state.apply(scroll, anchor: anchor, role: role) }
        view.requestSample()
    }
    static func dismantleUIView(_ view: ScrollProbe, coordinator: Coordinator) {
        view.handle = nil
        coordinator.reset()
    }
}

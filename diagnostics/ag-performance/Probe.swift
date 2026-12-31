// This file is included separately in the three instrumented Swift modules.
// The counters are shared in the library and accept neither strings nor objects.
@_silgen_name("encoreAGMark")
private func agMark(_ index: UInt32)
@_silgen_name("encoreAGStart")
private func agStart() -> UInt64
@_silgen_name("encoreAGEnd")
private func agEnd(_ index: UInt32, _ start: UInt64)

enum AGMetric: UInt32 {
    case writes, scheduled, batches, retried, readers, candidates, fallbacks
    case windowRequests, windowBuilds, changeBodies, targetBodies
    case scrollRequests, scrollRuns, dragging, coasting, refreshing
    case targetSearches, hostLayouts, layoutDeferred
    case layoutUs, windowUs, scrollUs, targetUs, readerUs
    case mainCpuUs, layoutMaxUs, layoutOver8, layoutOver16, layoutOver50, reschedules, requestsDeferred
    case nudgeRuns, nudgeUs, markerMakes, markerUpdates, markerJoins, markerLeaves, markerLayouts, identities, identityUs
    case targetRuns, targetNotifyUs, bindingChanges, reports, scrollTos, anchorMoves, geometryCalls, geometryChanges, geometryUs
    case visibilityRuns, visibilityActions, visibilityUs, attachments, attachUs, scrollMaxUs
    case motionUp, motionDown, nearTop, sizeUp, sizeDown, bigGrow, bigShrink, offsetJump, compensated, edgeGrow, extentChanges, preventedResets, pendingReports, explicitOffsets, explicitIDs, anchorInitial, anchorBottom
    func count() { agMark(rawValue) }
    static func start() -> UInt64 { agStart() }
    func elapsed(_ start: UInt64) { agEnd(rawValue, start) }
}

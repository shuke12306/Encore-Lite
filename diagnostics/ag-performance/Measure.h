#pragma once
#include <stddef.h>
#include <math.h>
#include <stdint.h>
#include <stdbool.h>
#include "../../shims/mobile/WindowRefreshPolicy.h"

// The first index is zero. Only numeric totals are passed from the shims.
#define AG_METRICS(X) \
    X(writes) X(scheduled) X(batches) X(retried) X(readers) X(candidates) X(fallbacks) \
    X(windowRequests) X(windowBuilds) X(changeBodies) X(targetBodies) \
    X(scrollRequests) X(scrollRuns) X(dragging) X(coasting) X(refreshing) \
    X(targetSearches) X(hostLayouts) X(layoutDeferred) \
    X(layoutUs) X(windowUs) X(scrollUs) X(targetUs) X(readerUs) \
    X(mainCpuUs) X(layoutMaxUs) X(layoutOver8) X(layoutOver16) X(layoutOver50) X(reschedules) X(requestsDeferred) \
    X(nudgeRuns) X(nudgeUs) X(markerMakes) X(markerUpdates) X(markerJoins) X(markerLeaves) X(markerLayouts) X(identities) X(identityUs) \
    X(targetRuns) X(targetNotifyUs) X(bindingChanges) X(reports) X(scrollTos) X(anchorMoves) X(geometryCalls) X(geometryChanges) X(geometryUs) \
    X(visibilityRuns) X(visibilityActions) X(visibilityUs) X(attachments) X(attachUs) X(scrollMaxUs) \
    X(motionUp) X(motionDown) X(nearTop) X(sizeUp) X(sizeDown) X(bigGrow) X(bigShrink) X(offsetJump) X(compensated) X(edgeGrow) X(extentChanges) X(preventedResets) X(pendingReports) X(explicitOffsets) X(explicitIDs) X(anchorInitial) X(anchorBottom)
#define AG_SLOT(x) AG_##x,
enum { AG_METRICS(AG_SLOT) AG_count };
#undef AG_SLOT
enum { AG_windowMs = 125, AG_sessionMs = 90000, AG_limit = 6 };

typedef struct {
    uint32_t ticks, gapMaxUs, over33, over50, over100, periodMinUs, periodMaxUs;
    uint32_t pings, queueMaxUs, queueOver50;
    uint32_t values[AG_count];
} AGSample;

static inline bool agAllowed(const char *identifier) {
    return encoreUsesTargetedRefresh(identifier);
}
static inline bool agLive(uint32_t serial, uint32_t ticket, bool running) {
    return running && ticket == serial && serial > 0 && serial <= AG_limit;
}
// The measurements describe movement, not the reason an app added rows.
// No absolute geometry, scroll object, row or message ID goes to disk.
typedef struct { double height, offset, viewport; uint32_t run; } AGTravel;
static inline void agTravel(AGTravel *prev, uint32_t run, double height, double offset,
                            double viewport, uint32_t *counts) {
    if (!run || !isfinite(height) || !isfinite(offset) || !isfinite(viewport) ||
        viewport < 160 || height <= 0) { prev->run = 0; return; }
    if (prev->run == run && fabs(prev->viewport - viewport) < 1) {
        double dh = height - prev->height, dy = offset - prev->offset;
        bool edge = fmin(prev->offset, offset) <= viewport;
        if (fabs(dh) >= 1 || fabs(dy) >= 0.5) {
            counts[AG_motionUp] += dy <= -0.5;
            counts[AG_motionDown] += dy >= 0.5;
            counts[AG_nearTop] += edge;
            counts[AG_sizeUp] += dh >= 1;
            counts[AG_sizeDown] += dh <= -1;
            counts[AG_bigGrow] += dh >= viewport * 0.5;
            counts[AG_bigShrink] += dh <= -viewport * 0.5;
            counts[AG_edgeGrow] += edge && dh >= viewport * 0.5;
            counts[AG_offsetJump] += fabs(dy) >= viewport * 0.5;
            counts[AG_compensated] += dh >= viewport * 0.5 && fabs(dy - dh) < viewport * 0.15;
        }
    } else if (prev->run == run) ++counts[AG_extentChanges];
    *prev = (AGTravel){height, offset, viewport, run};
}
static inline void agFrame(AGSample *s, uint32_t gap, uint32_t period) {
    ++s->ticks;
    if (gap > s->gapMaxUs) s->gapMaxUs = gap;
    s->over33 += gap > 33333;
    s->over50 += gap > 50000;
    s->over100 += gap > 100000;
    if (period && (!s->periodMinUs || period < s->periodMinUs)) s->periodMinUs = period;
    if (period > s->periodMaxUs) s->periodMaxUs = period;
}
static inline void agPing(AGSample *s, uint32_t latency) {
    ++s->pings;
    if (latency > s->queueMaxUs) s->queueMaxUs = latency;
    s->queueOver50 += latency > 50000;
}
static inline bool agCut(uint64_t ageUs, uint64_t spanUs, bool end) {
    return end || spanUs >= AG_windowMs * 1000u || ageUs >= AG_sessionMs * 1000u;
}

#define AG_LOCAL __attribute__((visibility("hidden")))
AG_LOCAL void encoreAGScroll(void *view, uint32_t target);
AG_LOCAL void encoreAGMark(uint32_t index);
AG_LOCAL uint64_t encoreAGStart(void);
AG_LOCAL void encoreAGEnd(uint32_t index, uint64_t start);

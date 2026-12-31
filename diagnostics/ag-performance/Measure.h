#pragma once
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "../../shims/mobile/WindowRefreshPolicy.h"

// The first index is zero. Only numeric totals are passed from the shims.
#define AG_METRICS(X) \
    X(writes) X(scheduled) X(batches) X(retried) X(readers) X(candidates) X(fallbacks) \
    X(windowRequests) X(windowBuilds) X(changeBodies) X(targetBodies) \
    X(scrollRequests) X(scrollRuns) X(dragging) X(coasting) X(refreshing) \
    X(targetSearches) X(hostLayouts) X(layoutDeferred) \
    X(layoutUs) X(windowUs) X(scrollUs) X(targetUs) X(readerUs)
#define AG_SLOT(x) AG_##x,
enum { AG_METRICS(AG_SLOT) AG_count };
#undef AG_SLOT
enum { AG_windowMs = 250, AG_sessionMs = 60000, AG_limit = 6 };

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
// Alternate within one launch. A new process always starts on baseline.
static inline bool agTrial(uint32_t serial) {
    return serial && serial <= AG_limit && serial % 2 == 0;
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
AG_LOCAL uint32_t encoreAGDeferred(void);
AG_LOCAL void encoreAGMark(uint32_t index);
AG_LOCAL uint64_t encoreAGStart(void);
AG_LOCAL void encoreAGEnd(uint32_t index, uint64_t start);

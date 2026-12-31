#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <math.h>

// Deliberately numeric. No payloads, labels, view names, coordinates or wall clock.
#define CP_METRICS(M) \
 M(writes) M(scheduled) M(batches) M(retries) M(readers) M(fallbacks) \
 M(windowRequests) M(windowBuilds) M(windowUs) M(nudges) M(nudgeUs) \
 M(rootLayouts) M(layoutUs) M(layoutPeakUs) M(layoutOver16) M(deferred) \
 M(readerUs) M(targetBodies) M(targetSearches) M(targetUs)
#define CP_SLOT(x) cp_##x,
enum { CP_METRICS(CP_SLOT) cp_count };
#undef CP_SLOT
enum { cp_binMs = 250, cp_maxSeconds = 480, cp_maxRuns = 4 };
typedef struct {
    uint32_t ticks, gaps, maxGapUs, over33, over50, over100, periodMinUs, periodMaxUs;
    uint32_t pings, maxQueueUs, queueOver50;
    uint32_t samples, dragging, coasting, moving, grow, shrink, growthHalfScreen, transitions;
    uint32_t values[cp_count];
} Histogram;
typedef struct { double h, y, viewport; bool valid; } Geometry;

static inline bool permitted(const char *s) {
    return s && (!strcmp(s, "com.openai.chat") || !strcmp(s, "com.google.Antigravity"));
}
static inline bool expired(uint64_t elapsed) {
    return elapsed >= (uint64_t)cp_maxSeconds * 1000000;
}
static inline bool accepts(unsigned ticket, unsigned run, bool active) {
    return active && run && run == ticket && run <= cp_maxRuns;
}
static inline void tickStats(Histogram *r, uint32_t gap, uint32_t period) {
    r->ticks++;
    if (gap) {
        r->gaps++;
        if (gap > r->maxGapUs) r->maxGapUs = gap;
        r->over33 += gap > 33333;
        r->over50 += gap > 50000;
        r->over100 += gap > 100000;
    }
    if (period && (!r->periodMinUs || period < r->periodMinUs)) r->periodMinUs = period;
    if (period > r->periodMaxUs) r->periodMaxUs = period;
}
static inline void pingStats(Histogram *r, uint32_t latency) {
    r->pings++;
    r->queueOver50 += latency > 50000;
    if (latency > r->maxQueueUs) r->maxQueueUs = latency;
}
static inline void sampleGeometry(Histogram *r, Geometry *old, double height, double y,
                                  double viewport, bool tracking, bool coasting) {
    if (!(isfinite(height) && isfinite(y) && isfinite(viewport)) || viewport < 160 || height <= 0) {
        old->valid = false;
        return;
    }
    r->samples++;
    r->dragging += tracking;
    r->coasting += coasting;
    if (!old->valid || fabs(viewport - old->viewport) >= 1) {
        r->transitions++;
    } else {
        double d = height - old->h;
        r->grow += d >= 1;
        r->growthHalfScreen += d >= viewport * 0.5;
        r->shrink += d <= -1;
        r->moving += fabs(y - old->y) >= 0.5;
    }
    *old = (Geometry){height, y, viewport, true};
}
#define CP_LOCAL __attribute__((visibility("hidden")))
CP_LOCAL void encoreCPCount(uint32_t slot);
CP_LOCAL uint64_t encoreCPBegin(void);
CP_LOCAL void encoreCPEnd(uint32_t slot, uint64_t start);

#pragma once
#include <stdbool.h>
#include <stdint.h>

// Same foreground origin as the performance bins. No device clock, view
// identifiers, text, touch coordinates, input mode or keyboard events for keys.
enum {
    kStart=1, kWindow, kContact, kCovered, kBegin, kEnd,
    kWillShow, kDidShow, kWillHide, kDidHide, kFrame, kPoll,
    kReplacement, kStop, kUnresolved, kLift, kRetry, kResult, kSkip, kTarget,
    kSurveyDown, kSurveySoon, kSurveyLate, kSettle, kExit, kMounted
};
enum { focusMax=160, focusLifetimeMs=120000, focusWaitMs=450 };
enum {
    routeDirect=1, routeHost=2, routeControl=4, routeMarked=8,
    routeInteractive=16, routeEditable=32, routeLower=64, routeAttached=128
};

// Only a short, stationary, single-finger tap in the app's own message editor.
// No synthetic typing, no repeated activation, never move another editor's focus.
static inline bool focusShortTap(uint64_t durationUs, double travelSquared) {
    return durationUs <= 320000 && travelSquared >= 0 && travelSquared <= 64;
}
// No control or transcript cell, only the lower editor row inside a SwiftUI host.
static inline bool focusMaySettle(unsigned traits, double fromBottom) {
    return (traits & 2048u) && !(traits & (512u|1024u|64u|4096u)) &&
        fromBottom >= 58 && fromBottom <= 132;
}
static inline bool focusAllowsTap(unsigned route, uint64_t durationUs, double travelSquared) {
    const unsigned required=routeMarked|routeEditable|routeInteractive|routeLower|routeAttached;
    return (route & required)==required && !(route & routeControl) &&
        (route & (routeDirect|routeHost)) && focusShortTap(durationUs,travelSquared);
}
static inline bool focusCanRetry(bool same, bool canceled, bool busy, uint64_t elapsedUs) {
    return same && !canceled && !busy &&
        elapsedUs >= (uint64_t)focusWaitMs*1000 && elapsedUs <= 950000;
}
typedef struct {
    uint32_t at, kind, flags, value;
} FocusRow;
typedef struct {
    FocusRow rows[focusMax];
    unsigned count;
    bool done;
} FocusClock;

static inline bool focusAppend(FocusClock *c, uint32_t at, unsigned kind,
                               unsigned flags, unsigned value) {
    if (c->done || c->count >= focusMax || kind < kStart || kind > kMounted ||
        (c->count == 0) != (kind == kStart) || flags > 255 || value > 10000) return false;
    if (c->count) {
        const FocusRow last = c->rows[c->count-1];
        if (at < last.at || (kind == kPoll && flags == last.flags)) return false;
    }
    if (kind != kStop && (at >= focusLifetimeMs || c->count == focusMax - 1)) return false;
    c->rows[c->count++] = (FocusRow){at,kind,flags,value};
    if (kind == kStop) c->done = true;
    return true;
}

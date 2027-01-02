#pragma once
#include <stdbool.h>
#include <stdint.h>

// Same foreground origin as the performance bins. No device clock, view
// identifiers, text, touch coordinates, input mode or keyboard events for keys.
enum {
    kStart=1, kWindow, kContact, kCovered, kBegin, kEnd,
    kWillShow, kDidShow, kWillHide, kDidHide, kFrame, kPoll,
    kReplacement, kStop, kUnresolved, kLift, kRetry, kResult, kSkip, kTarget,
    kSurveyDown, kSurveySoon, kSurveyLate, kSettle, kExit, kMounted, kPath, kConfirmed
};
enum { focusMax=160, focusLifetimeMs=120000, focusWaitMs=320 };
enum {
    routeDirect=1, routeHost=2, routeControl=4, routeMarked=8,
    routeInteractive=16, routeEditable=32, routeLower=64, routeAttached=128
};

// Only a short, stationary, single-finger tap in the app's own message editor.
// No synthetic typing, no repeated activation, never move another editor's focus.
static inline bool focusShortTap(uint64_t durationUs, double travelSquared) {
    return durationUs <= 320000 && travelSquared >= 0 && travelSquared <= 64;
}
// The Codex placeholder and the editor under it are distinct views. Never
// infer a target by OR-ing traits from different controls. Require a unique
// attached editor with identical identity at all three samples.
enum {
    surveyInput=4, surveyVisible=8, surveyCovers=16, surveyEditable=32,
    surveyActive=64, surveyCapable=128, surveyControl=512, surveyList=1024,
    surveyHost=2048, surveyExhausted=4096
};
static inline bool focusCoveredTarget(unsigned traits, unsigned overlaps) {
    unsigned required=surveyHost|surveyCovers|surveyInput|surveyEditable|surveyCapable;
    unsigned excluded=surveyControl|surveyList|surveyActive|surveyExhausted;
    return overlaps==1 && (traits & required)==required && !(traits & excluded);
}
static inline bool focusMatchesBox(double widthRatio, double height, double midYRatio) {
    return widthRatio>=0.30 && widthRatio<=1.01 && height>=12 && height<=100 &&
        midYRatio>=0.64 && midYRatio<=1.0;
}
static inline bool focusCanRetry(bool same, bool canceled, bool busy, uint64_t elapsedUs) {
    return same && !canceled && !busy &&
        elapsedUs >= (uint64_t)focusWaitMs*1000 && elapsedUs <= 850000;
}
// Match only the backing editor observed behind a SwiftUI placeholder.
// Direct/visible editors, hidden views and unrelated input views keep UIKit's behavior.
static inline bool focusBackingEditor(bool messageInput, bool hidden, bool fadedAncestor,
                                      bool passiveAncestor, bool direct, bool hasText) {
    return messageInput && !hidden && fadedAncestor && passiveAncestor && !direct && !hasText;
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
    if (c->done || c->count >= focusMax || kind < kStart || kind > kConfirmed ||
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

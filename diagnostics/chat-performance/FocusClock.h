#pragma once
#include <stdbool.h>
#include <stdint.h>

// Same foreground origin as the performance bins. No device clock, view
// identifiers, text, touch coordinates, input mode or keyboard events for keys.
enum {
    kStart=1, kWindow, kContact, kCovered, kBegin, kEnd,
    kWillShow, kDidShow, kWillHide, kDidHide, kFrame, kPoll,
    kReplacement, kStop
};
enum { focusMax=160, focusLifetimeMs=120000 };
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
    if (c->done || c->count >= focusMax || kind < kStart || kind > kStop ||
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

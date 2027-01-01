#include "FocusClock.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    assert(focusMaySettle(2048,80));
    assert(focusMaySettle(2048|1|4|32|128,80));
    assert(!focusMaySettle(0,80));
    assert(!focusMaySettle(2048,57));
    assert(!focusMaySettle(2048,133));
    unsigned exclusions[]={64,512,1024,4096};
    for (unsigned i=0; i<4; i++) assert(!focusMaySettle(2048|exclusions[i],80));
    unsigned route = routeDirect|routeLower|routeMarked|routeAttached|routeInteractive|routeEditable;
    assert(focusAllowsTap(route,95000,4));
    assert(focusAllowsTap((route^routeDirect)|routeHost,320000,64));
    for (unsigned bit=1; bit<=routeAttached; bit*=2)
        if (route & bit) assert(!focusAllowsTap(route^bit,95000,1));
    assert(!focusAllowsTap(route|routeControl,95000,1));
    assert(!focusAllowsTap(route,320001,1));
    assert(!focusAllowsTap(route,100000,65));
    for (unsigned f=0; f<8; f++)
        assert(focusCanRetry(f&1,f&2,f&4,450000)==(f==1));
    assert(!focusCanRetry(true,false,false,449999));
    assert(!focusCanRetry(true,false,false,950001));
    FocusClock c = {0};
    assert(!focusAppend(&c,0,kContact,0,0));
    assert(focusAppend(&c,0,kStart,0,0));
    assert(!focusAppend(&c,0,kStart,0,0));
    assert(focusAppend(&c,37,kWindow,64,0));
    assert(!focusAppend(&c,99,kPoll,64,0));
    assert(focusAppend(&c,100,kContact,199,0));
    assert(focusAppend(&c,143,kBegin,207,0));
    assert(focusAppend(&c,10143,kWillShow,223,250));
    assert(!focusAppend(&c,10200,kFrame,256,100));
    assert(!focusAppend(&c,10200,kFrame,255,10001));
    assert(focusAppend(&c,10393,kDidShow,255,250));
    assert(c.rows[4].at-c.rows[3].at==10000);
    assert(!focusAppend(&c,10392,kEnd,199,0));
    assert(focusAppend(&c,10400,kStop,0,1));
    assert(!focusAppend(&c,10500,kEnd,0,0));
    c=(FocusClock){0};
    assert(focusAppend(&c,0,kStart,0,0));
    assert(focusAppend(&c,10,kTarget,199,route));
    assert(focusAppend(&c,105,kLift,199,1));
    assert(focusAppend(&c,556,kRetry,199,0));
    assert(focusAppend(&c,575,kBegin,207,0));
    assert(focusAppend(&c,576,kResult,207,1));
    assert(focusAppend(&c,801,kStop,255,1));
    c=(FocusClock){0};
    assert(focusAppend(&c,0,kStart,0,0));
    for (unsigned i=1;i<focusMax-1;i++) assert(focusAppend(&c,i,kFrame,0,0));
    assert(!focusAppend(&c,focusMax,kBegin,0,0));
    assert(focusAppend(&c,focusMax,kStop,0,4) && c.count==focusMax);
    c=(FocusClock){0};
    assert(focusAppend(&c,0,kStart,0,0));
    assert(!focusAppend(&c,focusLifetimeMs,kContact,0,0));
    assert(focusAppend(&c,focusLifetimeMs,kStop,0,4));
    puts("Passed focus clock order, timing, coalescing, bounds and teardown");
    return 0;
}

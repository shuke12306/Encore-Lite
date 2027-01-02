#include "FocusClock.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    // Three samples from the same static SwiftUI placeholder. Hidden
    // ancestors must not erase an otherwise eligible editor from the census.
    unsigned observed=surveyHost|surveyInput|surveyCovers|surveyEditable|surveyCapable;
    assert(focusCoveredTarget(observed,1));
    for (unsigned bit=1;bit<=surveyExhausted;bit*=2) {
        if (observed & bit) assert(!focusCoveredTarget(observed^bit,1));
        if ((surveyList|surveyControl|surveyActive|surveyExhausted)&bit)
            assert(!focusCoveredTarget(observed|bit,1));
    }
    assert(!focusCoveredTarget(observed,0) && !focusCoveredTarget(observed,2));
    assert(!focusCoveredTarget(surveyHost,1));
    assert(focusMatchesBox(.75,48,.82));
    assert(!focusMatchesBox(.29,48,.82) && !focusMatchesBox(.75,8,.82));
    assert(!focusMatchesBox(.82,180,.82) && !focusMatchesBox(.75,48,.45));
    assert(focusShortTap(65000,1));
    assert(!focusShortTap(340000,1) && !focusShortTap(65000,72));
    for (unsigned f=0; f<8; f++)
        assert(focusCanRetry(f&1,f&2,f&4,focusWaitMs*1000)==(f==1));
    assert(!focusCanRetry(true,false,false,focusWaitMs*1000-1));
    assert(!focusCanRetry(true,false,false,850001));
    for (unsigned mask=0; mask<64; ++mask)
        assert(focusBackingEditor(mask&1,mask&2,mask&4,mask&8,mask&16,mask&32)==(mask==13));
    assert(focusCanRetry(true,false,false,850000));
    assert(!focusShortTap(70000,81) && focusShortTap(320000,64));
    unsigned route = routeDirect|routeLower|routeMarked|routeAttached|routeInteractive|routeEditable;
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

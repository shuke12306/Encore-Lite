#include "Measure.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    assert(agAllowed("com.google.Antigravity"));
    assert(!agAllowed(NULL) && !agAllowed("com.openai.chat") && !agAllowed("com.google.Antigravity.widget"));
    assert(!agAllowed("com.google.photos") && !agAllowed("com.google.one"));
    assert(agLive(1, 1, true) && !agLive(2, 1, true) && !agLive(1, 1, false));
    assert(!agLive(0, 0, true) && !agLive(AG_limit + 1, AG_limit + 1, true));
    assert(!agCut(124999, 124999, false));
    assert(agCut(130000, 125000, false) && agCut(5000, 5000, true));
    assert(agCut(90000000, 10000, false));
    uint32_t c[AG_count] = {0};
    AGTravel pos = {0};
    agTravel(&pos, 1, 10000, 1300, 800, c);
    agTravel(&pos, 1, 10000, 1292, 800, c);
    agTravel(&pos, 1, 10000, 1292, 800, c);
    assert(c[AG_motionUp] == 1 && !c[AG_nearTop] && !c[AG_sizeUp]);
    agTravel(&pos, 1, 10005, 700, 800, c);
    assert(c[AG_sizeUp] == 1 && !c[AG_bigGrow]);
    agTravel(&pos, 1, 14205, 4900, 800, c);
    assert(c[AG_edgeGrow] == 1 && c[AG_bigGrow] == 1 && c[AG_compensated] == 1);
    agTravel(&pos, 2, 20000, 20, 800, c);
    agTravel(&pos, 2, 27000, 20, 600, c);
    assert(c[AG_bigGrow] == 1 && c[AG_extentChanges] == 1);
    agTravel(&pos, 2, 30000, 35, 600, c);
    assert(c[AG_edgeGrow] == 2 && c[AG_compensated] == 1);
    agTravel(&pos, 2, NAN, 20, 600, c);
    agTravel(&pos, 2, 50000, 20, 600, c);
    assert(c[AG_bigGrow] == 2);
    AGSample s = {0};
    agFrame(&s, 0, 8333);
    agFrame(&s, 16667, 16667);
    agFrame(&s, 33333, 33333);
    agFrame(&s, 50000, 0);
    agFrame(&s, 100000, 16667);
    agFrame(&s, 180000, 16667);
    assert(s.ticks == 6 && s.over33 == 3 && s.over50 == 2 && s.over100 == 1);
    assert(s.gapMaxUs == 180000 && s.periodMinUs == 8333 && s.periodMaxUs == 33333);
    agPing(&s, 999);
    agPing(&s, 50000);
    agPing(&s, 220000);
    assert(s.pings == 3 && s.queueOver50 == 1 && s.queueMaxUs == 220000);
    puts("Antigravity motion, content growth, compensation, scope, session limits, display intervals and queue delay checks passed");
    return 0;
}

#include "Measure.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    assert(agAllowed("com.google.Antigravity"));
    assert(!agAllowed(NULL) && !agAllowed("com.openai.chat") && !agAllowed("com.google.Antigravity.widget"));
    assert(!agAllowed("com.google.photos") && !agAllowed("com.google.one"));
    assert(agLive(1, 1, true) && !agLive(2, 1, true) && !agLive(1, 1, false));
    assert(!agLive(0, 0, true) && !agLive(AG_limit + 1, AG_limit + 1, true));
    for (uint32_t i = 0; i <= AG_limit + 2; ++i)
        assert(agTrial(i) == (i == 2 || i == 4 || i == 6));
    assert(!agCut(249999, 249999, false));
    assert(agCut(300000, 250000, false) && agCut(5000, 5000, true));
    assert(agCut(60000000, 10000, false));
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
    puts("Antigravity scope, session limits, display intervals and queue delay checks passed");
    return 0;
}

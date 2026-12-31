#include "Stats.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    assert(permitted("com.openai.chat") && permitted("com.google.Antigravity"));
    assert(!permitted(0) && !permitted("com.openai.chat.Share") && !permitted("com.google.Photos"));
    assert(!accepts(1, 2, true) && !accepts(1, 1, false) && accepts(4, 4, true) && !accepts(5, 5, true));
    assert(!expired(479999999) && expired(480000000));
    Histogram r = {0};
    tickStats(&r,0,16667); tickStats(&r,50000,8333); tickStats(&r,100000,16667); tickStats(&r,100001,0);
    assert(r.ticks==4 && r.gaps==3 && r.maxGapUs==100001 && r.over33==3 && r.over50==2 && r.over100==1);
    assert(r.periodMinUs==8333 && r.periodMaxUs==16667);
    pingStats(&r,34000); pingStats(&r,53000);
    assert(r.pings==2 && r.maxQueueUs==53000 && r.queueOver50==1);
    Geometry g={0};
    sampleGeometry(&r,&g,2400,600,640,false,false);
    sampleGeometry(&r,&g,2420,620,640,false,false);
    sampleGeometry(&r,&g,3000,620,640,true,false);
    sampleGeometry(&r,&g,3000,720,640,false,true);
    sampleGeometry(&r,&g,2400,200,400,false,false);
    sampleGeometry(&r,&g,NAN,1,580,false,false);
    sampleGeometry(&r,&g,7600,160,400,false,false);
    assert(r.samples==6 && r.dragging==1 && r.coasting==1 && r.grow==2 && r.shrink==0);
    assert(r.growthHalfScreen==1 && r.transitions==3 && r.moving==2);
    puts("Passed scope, lifetime, display gap, queue latency and scroll geometry checks");
    return 0;
}

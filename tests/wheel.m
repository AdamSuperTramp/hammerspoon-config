// Exercise the real tap callback in memory. No events posted to the desktop.
#import "../tools/finder-wheel/wheel.m"
static bool testServer;
#import <assert.h>

static int packet(Wheel *w, int ms, int points, int phase, int momentum, bool precise) {
    CGEventRef e = CGEventCreateScrollWheelEvent(NULL,precise?kCGScrollEventUnitPixel:kCGScrollEventUnitLine,1,points);
    CGEventSetFlags(e,0);
    CGEventSetTimestamp(e,(ms+1000)*1000000ULL);
    CGEventSetIntegerValueField(e,kCGScrollWheelEventScrollPhase,phase);
    CGEventSetIntegerValueField(e,kCGScrollWheelEventMomentumPhase,momentum);
    CGEventSetIntegerValueField(e,kCGEventSourceUnixProcessID,testServer?42:0);
    CGEventSetIntegerValueField(e,kCGEventSourceStateID,testServer?0:1);
    CGEventSetIntegerValueField(e,kCGScrollWheelEventIsContinuous,precise);
    CGEventSetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis1,points);
    CGEventRef result=wheelEvent(NULL,kCGEventScrollWheel,e,w);
    int delta=0;
    if (result) {
        NSEvent *ns=[NSEvent eventWithCGEvent:e];
        delta=ns.scrollingDeltaY;
        if (precise && (!testServer || phase || momentum || abs(points)<10)) assert(ns.hasPreciseScrollingDeltas);
        else assert(!ns.hasPreciseScrollingDeltas && ns.phase==0);
    }
    CFRelease(e);
    return delta;
}
static void precision(int y, int x) {
    CGEventRef e=CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitPixel,2,2*y,2*x);
    CGEventSetIntegerValueField(e,(CGEventField)137,0);
    restorePrecision(e,2*y,2*x);
    NSEvent *ns=[NSEvent eventWithCGEvent:e];
    assert(ns.hasPreciseScrollingDeltas && ns.directionInvertedFromDevice);
    assert(ns.scrollingDeltaY==y && ns.scrollingDeltaX==x);
    assert(fabs(ns.deltaY-y/10.0)<0.001 && fabs(ns.deltaX-x/10.0)<0.001);
    CFRelease(e);
}

int main(void) {
    @autoreleasepool {
        for (int speed=1; speed<=3; speed++) {
            Wheel local={.speed=speed,.reverse=true};
            assert(packet(&local,0,1,0,0,false)==-1);
            assert(packet(&local,200,1,0,0,false)==-1);
            int medium=packet(&local,240,1,0,0,false);
            int rapid=packet(&local,255,1,0,0,false);
            assert(rapid==-(2+speed*2) && rapid<medium && medium<-1);
            assert(packet(&local,265,-1,0,0,false)==1);
            assert(packet(&local,500,-1,0,0,false)==1);
            printf("speed %d: 200/40/15 ms => 1/%d/%d lines\n",speed,-medium,-rapid);
        }
        Wheel w={.speed=3,.reverse=true};
        assert(packet(&w,0,1,0,0,false)==-1);
        assert(packet(&w,10,1,0,0,false)<-1);
        assert(packet(&w,20,-1,0,0,false)==1);
        assert(packet(&w,30,7,1,0,true)==7);
        assert(packet(&w,40,6,0,1,true)==6);
        assert(packet(&w,50,5,0,0,true)==5);
        for (int i=-100;i<=100;i++) {
            precision(i,0);
            precision(0,i);
            precision(i,-i);
        }
        testServer=true;
        w.mini=true;
        assert(packet(&w,470,36,0,0,true)==1); // unrelated process
        assert(packet(&w,480,5,0,0,true)==5);
        assert(packet(&w,490,30,2,0,true)==30);
        assert(packet(&w,500,-960,0,0,true)==-1);
        assert(packet(&w,507,-960,0,0,true)==-1);
        assert(packet(&w,510,960,0,0,true)==1);
        w.reverse=false;
        assert(packet(&w,520,960,0,0,true)==1);
        puts("PASS native wheel and remote gestures");
    }
}

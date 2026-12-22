// Exercise the real tap callback in memory. No events posted to the desktop.
#import "../tools/finder-wheel/wheel.m"
static bool testServer;
#import <assert.h>

static uint64_t msToTicks(int ms) {
    static mach_timebase_info_data_t tb;
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (uint64_t)((double)ms * 1e6 * tb.denom / tb.numer);
}

static int packet(Wheel *w, int ms, int points, int phase, int momentum, bool precise) {
    CGEventRef e = CGEventCreateScrollWheelEvent(NULL,precise?kCGScrollEventUnitPixel:kCGScrollEventUnitLine,1,points);
    CGEventSetFlags(e,0);
    // Match kCGHIDEventTap's real Mach tick units (41.67 ns/tick on Apple Silicon).
    CGEventSetTimestamp(e,msToTicks(ms+1000));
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
    CGEventRef e=CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitPixel,2,y,x);
    CGEventSetIntegerValueField(e,(CGEventField)137,0);
    CGEventSetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis1,y);
    CGEventSetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis2,x);
    NSEvent *before=[NSEvent eventWithCGEvent:e];
    double linesY=before.deltaY, linesX=before.deltaX;
    CGEventTimestamp timestamp=CGEventGetTimestamp(e);
    assert(uuScroll(e,y,x)==e && CGEventGetTimestamp(e)==timestamp);
    NSEvent *ns=[NSEvent eventWithCGEvent:e];
    assert(ns.hasPreciseScrollingDeltas && ns.directionInvertedFromDevice);
    assert(ns.scrollingDeltaY==y && ns.scrollingDeltaX==x);
    assert(ns.deltaY==linesY && ns.deltaX==linesX);
    CFRelease(e);
}

static void remoteWheel(int lines, bool horizontal) {
    int y=horizontal?0:120*lines, x=horizontal?120*lines:0;
    CGEventRef e=CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitPixel,2,y,x);
    CGEventSetIntegerValueField(e,(CGEventField)137,0);
    uuScroll(e,y,x);
    NSEvent *ns=[NSEvent eventWithCGEvent:e];
    assert(!ns.hasPreciseScrollingDeltas && !ns.directionInvertedFromDevice);
    assert(ns.scrollingDeltaY==y/120 && ns.scrollingDeltaX==x/120);
    CFRelease(e);
}

int main(void) {
    @autoreleasepool {
        // Native macOS acceleration (speed = 0) preserves original magnitude while applying reversal.
        Wheel native={.speed=0,.reverse=true};
        assert(packet(&native,0,5,0,0,false)==-5);
        assert(packet(&native,15,-3,0,0,false)==3);
        // Mac Mouse Fix 3.0.8 smooth=off curves across low/medium/high and precise on/off.
        int maxLines[3] = {4, 6, 8};
        int minOff[3]   = {2, 3, 4};
        for (int speed=1; speed<=3; speed++) {
            Wheel p={.speed=speed,.precise=true,.reverse=true};
            assert(packet(&p,0,1,0,0,false)==-1);
            assert(packet(&p,200,1,0,0,false)==-1);
            int mid=packet(&p,260,1,0,0,false);
            int fast=packet(&p,275,1,0,0,false);
            int fast2=packet(&p,290,1,0,0,false);
            // After three 15 ms gaps, RollingAverage(3) reaches 15 ms (peak speed).
            assert(packet(&p,305,1,0,0,false)==-maxLines[speed-1]);
            assert(fast2<=fast && fast<=mid && mid<=-1);
            assert(packet(&p,320,-1,0,0,false)==1);
            assert(packet(&p,520,-1,0,0,false)==1);
            Wheel np={.speed=speed,.precise=false,.reverse=true};
            assert(packet(&np,0,1,0,0,false)==-minOff[speed-1]);
            assert(packet(&np,200,1,0,0,false)==-minOff[speed-1]);
            printf("MMF speed %d: precise=1 (1..%d), precise=0 (%d..%d) [60ms=%d]\n",
                speed, maxLines[speed-1], minOff[speed-1], maxLines[speed-1], -mid);
        }
        Wheel w={.speed=3,.precise=true,.reverse=true};
        assert(packet(&w,0,1,0,0,false)==-1);
        assert(packet(&w,15,1,0,0,false)<-1);
        assert(packet(&w,30,-1,0,0,false)==1);
        assert(packet(&w,40,7,1,0,true)==7);
        assert(packet(&w,50,6,0,1,true)==6);
        assert(packet(&w,60,5,0,0,true)==5);
        for (int i=-100;i<=100;i++) {
            precision(i,0);
            precision(0,i);
            precision(i,-i);
        }
        for (int i=-8;i<=8;i++) if (i) {
            remoteWheel(i,false);
            remoteWheel(i,true);
        }
        precision(119,0);
        precision(121,0);
        precision(120,2);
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

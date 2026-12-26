#import "ui/Views.h"

@implementation QMXMeterView {
    double _peak;
    CFTimeInterval _peakTime;
}

- (BOOL)isFlipped { return YES; }
- (NSSize)intrinsicContentSize { return NSMakeSize(260, 46); }

- (void)setValue:(double)v {
    _value = v;
    CFTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (v >= _peak || now - _peakTime > 1.5) { _peak = v; _peakTime = now; }
    self.needsDisplay = YES;
}
- (void)setTransmitting:(BOOL)t { _transmitting = t; self.needsDisplay = YES; }

- (void)drawRect:(NSRect)dirty {
    NSRect b = self.bounds;
    [[NSColor colorWithWhite:0.08 alpha:1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:6 yRadius:6] fill];

    const CGFloat pad = 10;
    NSRect bar = NSMakeRect(pad, 24, b.size.width - 2 * pad, 12);
    NSFont *f = [NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightRegular];
    NSDictionary *lab = @{NSFontAttributeName : f, NSForegroundColorAttributeName : [NSColor colorWithWhite:0.7 alpha:1]};
    NSDictionary *labRed = @{NSFontAttributeName : f, NSForegroundColorAttributeName : [NSColor systemRedColor]};

    // Scale: raw 0..15 = S0..S9 (2 per S-unit... approx), 15..30 = +10..+60 dB.
    struct { double raw; const char *t; } ticks[] = {{1.7, "1"}, {5, "3"}, {8.3, "5"}, {11.7, "7"},
                                                     {15, "9"}, {20, "+20"}, {25, "+40"}, {30, "+60"}};
    for (auto &t : ticks) {
        CGFloat x = NSMinX(bar) + bar.size.width * t.raw / 30.0;
        NSString *s = [NSString stringWithUTF8String:t.t];
        CGFloat w = [s sizeWithAttributes:lab].width;
        [s drawAtPoint:NSMakePoint(x - w / 2, 6) withAttributes:t.raw > 15 ? labRed : lab];
        [[NSColor colorWithWhite:0.4 alpha:1] setFill];
        NSRectFill(NSMakeRect(x, 19, 1, 4));
    }
    [@"S" drawAtPoint:NSMakePoint(2, 6) withAttributes:lab];

    [[NSColor colorWithWhite:0.18 alpha:1] setFill];
    NSRectFill(bar);
    if (_transmitting) {
        [[NSColor systemRedColor] setFill];
        NSRectFill(bar);
        NSString *tx = @"TRANSMIT";
        NSDictionary *a = @{NSFontAttributeName : [NSFont boldSystemFontOfSize:10], NSForegroundColorAttributeName : NSColor.whiteColor};
        CGFloat w = [tx sizeWithAttributes:a].width;
        [tx drawAtPoint:NSMakePoint(NSMidX(bar) - w / 2, NSMinY(bar) - 1) withAttributes:a];
        return;
    }
    double v = MAX(0, MIN(30, _value));
    CGFloat w9 = bar.size.width * 0.5;
    CGFloat w = bar.size.width * v / 30.0;
    [[NSColor colorWithRed:0.2 green:0.85 blue:0.4 alpha:1] setFill];
    NSRectFill(NSMakeRect(NSMinX(bar), NSMinY(bar), MIN(w, w9), bar.size.height));
    if (w > w9) {
        [[NSColor colorWithRed:1 green:0.3 blue:0.25 alpha:1] setFill];
        NSRectFill(NSMakeRect(NSMinX(bar) + w9, NSMinY(bar), w - w9, bar.size.height));
    }
    CGFloat px = NSMinX(bar) + bar.size.width * MAX(0, MIN(30, _peak)) / 30.0;
    [[NSColor whiteColor] setFill];
    NSRectFill(NSMakeRect(px - 1, NSMinY(bar), 2, bar.size.height));
}

@end

#pragma once
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Large VFO readout. Scroll over a digit to tune by that digit, click the
// top/bottom half of a digit to step it, arrow keys tune by stepHz.
@interface QMXFrequencyView : NSView
@property(nonatomic) long long hz;
@property(nonatomic) CGFloat fontSize;
@property(nonatomic) BOOL dimmed;
@property(nonatomic) long long stepHz;
@property(nonatomic, strong) NSColor *digitColor;
@property(nonatomic, copy, nullable) void (^onChange)(long long hz);
@end

// S-meter on the TS-480 0..30 scale (S9 ~= 15).
@interface QMXMeterView : NSView
@property(nonatomic) double value;
@property(nonatomic) BOOL transmitting;
@end

// Spectrum trace on top, scrolling waterfall below.
@interface QMXWaterfallView : NSView
@property(nonatomic) double loHz;   // left edge, display units
@property(nonatomic) double hiHz;   // right edge
@property(nonatomic) double markerHz;          // RX marker, NAN = none
@property(nonatomic) double passLoHz, passHiHz;  // shaded passband
@property(nonatomic) NSInteger palette;        // 0 classic, 1 grey, 2 fire
@property(nonatomic, copy, nullable) NSString * (^axisLabel)(double hz);
@property(nonatomic, copy, nullable) NSString * (^hoverLabel)(double hz);
@property(nonatomic, copy, nullable) void (^onClick)(double hz);
@property(nonatomic, copy, nullable) void (^onScroll)(double steps);
// n normalised values (0..1) spanning loHz..hiHz.
- (void)addRow:(const float *)values count:(int)n;
// Shift history sideways (positive = content moves left), for retuning in I/Q mode.
- (void)shiftColumns:(int)cols;
- (void)clear;
@end

NS_ASSUME_NONNULL_END

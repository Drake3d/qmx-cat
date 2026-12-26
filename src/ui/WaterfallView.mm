#import "ui/Views.h"

#include <cmath>
#include <vector>

static const int kCols = 1024;
static const int kRows = 700;

@implementation QMXWaterfallView {
    std::vector<uint32_t> _pixels;  // kCols x kRows RGBA, row 0 = newest
    std::vector<float> _trace;      // latest row, for the spectrum trace
    uint32_t _lut[256];
    NSInteger _lutFor;
    double _hoverX;
    double _scrollAccum;
    NSPoint _downPoint;
    BOOL _dragging;
    NSTrackingArea *_tracking;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _pixels.assign(kCols * kRows, 0xFF000000);
        _trace.assign(kCols, 0.0f);
        _markerHz = NAN;
        _passLoHz = _passHiHz = NAN;
        _hoverX = -1;
        _lutFor = -1;
        _loHz = 0;
        _hiHz = 3000;
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

static uint32_t rgba(double r, double g, double b) {
    auto c = [](double v) { return (uint32_t)lround(fmax(0, fmin(1, v)) * 255); };
    return 0xFF000000u | (c(b) << 16) | (c(g) << 8) | c(r);  // little-endian RGBA bytes
}

- (void)buildLut {
    struct Stop { double p, r, g, b; };
    std::vector<Stop> stops;
    switch (_palette) {
        case 1: stops = {{0, 0, 0, 0}, {1, 1, 1, 1}}; break;
        case 2: stops = {{0, 0, 0, 0}, {0.35, 0.5, 0, 0.1}, {0.6, 0.95, 0.3, 0}, {0.85, 1, 0.85, 0.2}, {1, 1, 1, 0.9}}; break;
        default:
            stops = {{0, 0, 0, 0.05}, {0.2, 0, 0.05, 0.45}, {0.4, 0, 0.55, 0.85}, {0.6, 0.1, 0.9, 0.4},
                     {0.78, 1, 0.9, 0}, {0.9, 1, 0.3, 0}, {1, 1, 1, 1}};
    }
    for (int i = 0; i < 256; ++i) {
        double p = i / 255.0;
        size_t k = 1;
        while (k < stops.size() - 1 && p > stops[k].p) ++k;
        const Stop &a = stops[k - 1], &b = stops[k];
        double t = (p - a.p) / fmax(1e-9, b.p - a.p);
        t = fmax(0, fmin(1, t));
        _lut[i] = rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t);
    }
    _lutFor = _palette;
}

- (void)clear {
    std::fill(_pixels.begin(), _pixels.end(), 0xFF000000);
    std::fill(_trace.begin(), _trace.end(), 0.0f);
    self.needsDisplay = YES;
}

- (void)shiftColumns:(int)cols {
    if (cols == 0) return;
    if (abs(cols) >= kCols) { [self clear]; return; }
    for (int r = 0; r < kRows; ++r) {
        uint32_t *row = _pixels.data() + (size_t)r * kCols;
        if (cols > 0) {
            memmove(row, row + cols, sizeof(uint32_t) * (kCols - cols));
            std::fill(row + kCols - cols, row + kCols, 0xFF000000u);
        } else {
            memmove(row - cols, row, sizeof(uint32_t) * (kCols + cols));
            std::fill(row, row - cols, 0xFF000000u);
        }
    }
    self.needsDisplay = YES;
}

- (void)addRow:(const float *)values count:(int)n {
    if (_lutFor != _palette) [self buildLut];
    memmove(_pixels.data() + kCols, _pixels.data(), sizeof(uint32_t) * kCols * (kRows - 1));
    for (int c = 0; c < kCols; ++c) {
        int src = (int)((long)c * n / kCols);
        float v = (src >= 0 && src < n) ? values[src] : 0;
        v = fmaxf(0, fminf(1, v));
        _pixels[c] = _lut[(int)(v * 255)];
        _trace[c] = v;
    }
    self.needsDisplay = YES;
}

- (double)hzForX:(double)x {
    return _loHz + (x / self.bounds.size.width) * (_hiHz - _loHz);
}
- (double)xForHz:(double)hz {
    return (hz - _loHz) / (_hiHz - _loHz) * self.bounds.size.width;
}

- (void)drawRect:(NSRect)dirty {
    NSRect b = self.bounds;
    const CGFloat specH = MAX(90, floor(b.size.height * 0.3));
    const CGFloat axisH = 18;
    NSRect axisR = NSMakeRect(0, specH, b.size.width, axisH);
    NSRect wfR = NSMakeRect(0, specH + axisH, b.size.width, b.size.height - specH - axisH);

    [[NSColor colorWithRed:0.03 green:0.04 blue:0.07 alpha:1] setFill];
    NSRectFill(b);
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;

    // Grid + axis labels.
    double span = _hiHz - _loHz;
    double raw = span / 8;
    double mag = pow(10, floor(log10(fmax(raw, 1e-9))));
    double step = mag;
    for (double m : {1.0, 2.0, 2.5, 5.0, 10.0})
        if (m * mag >= raw) { step = m * mag; break; }
    NSDictionary *lab = @{NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular],
                          NSForegroundColorAttributeName : [NSColor colorWithWhite:0.7 alpha:1]};
    [[NSColor colorWithWhite:0.1 alpha:1] setFill];
    NSRectFill(axisR);
    for (double f = ceil(_loHz / step) * step; f <= _hiHz; f += step) {
        CGFloat x = floor([self xForHz:f]) + 0.5;
        [[NSColor colorWithWhite:1 alpha:0.08] setFill];
        NSRectFill(NSMakeRect(x, 0, 1, specH));
        [[NSColor colorWithWhite:1 alpha:0.35] setFill];
        NSRectFill(NSMakeRect(x, specH, 1, 4));
        NSString *s = _axisLabel ? _axisLabel(f) : [NSString stringWithFormat:@"%.0f", f];
        CGFloat w = [s sizeWithAttributes:lab].width;
        [s drawAtPoint:NSMakePoint(x - w / 2, specH + 3) withAttributes:lab];
    }
    for (int i = 1; i < 4; ++i) {
        [[NSColor colorWithWhite:1 alpha:0.06] setFill];
        NSRectFill(NSMakeRect(0, floor(specH * i / 4.0), b.size.width, 1));
    }

    // Waterfall image.
    if (wfR.size.height > 1) {
        int rows = MIN(kRows, (int)ceil(wfR.size.height));
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CFDataRef data = CFDataCreate(nullptr, (const UInt8 *)_pixels.data(), sizeof(uint32_t) * kCols * rows);
        CGDataProviderRef prov = CGDataProviderCreateWithCFData(data);
        CGImageRef img = CGImageCreate(kCols, rows, 8, 32, kCols * 4, cs,
                                       kCGImageAlphaNoneSkipLast | kCGBitmapByteOrderDefault, prov, nullptr,
                                       false, kCGRenderingIntentDefault);
        CGContextSaveGState(ctx);
        CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
        // Flipped view: flip back so row 0 (newest) is at the top.
        CGContextTranslateCTM(ctx, 0, NSMinY(wfR) + rows);
        CGContextScaleCTM(ctx, 1, -1);
        CGContextDrawImage(ctx, CGRectMake(0, 0, b.size.width, rows), img);
        CGContextRestoreGState(ctx);
        CGImageRelease(img);
        CGDataProviderRelease(prov);
        CFRelease(data);
        CGColorSpaceRelease(cs);
    }

    // Spectrum trace.
    NSBezierPath *line = [NSBezierPath bezierPath];
    NSBezierPath *fill = [NSBezierPath bezierPath];
    [fill moveToPoint:NSMakePoint(0, specH)];
    for (int c = 0; c < kCols; ++c) {
        CGFloat x = (c + 0.5) * b.size.width / kCols;
        CGFloat y = specH - 2 - _trace[c] * (specH - 6);
        if (c == 0) [line moveToPoint:NSMakePoint(x, y)]; else [line lineToPoint:NSMakePoint(x, y)];
        [fill lineToPoint:NSMakePoint(x, y)];
    }
    [fill lineToPoint:NSMakePoint(b.size.width, specH)];
    [fill closePath];
    NSGradient *g = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithRed:0.2 green:0.7 blue:1 alpha:0.45]
                                                  endingColor:[NSColor colorWithRed:0.2 green:0.7 blue:1 alpha:0.03]];
    [g drawInBezierPath:fill angle:90];
    [[NSColor colorWithRed:0.55 green:0.88 blue:1 alpha:1] setStroke];
    line.lineWidth = 1.2;
    [line stroke];

    // Passband + RX marker over both panes.
    if (!std::isnan(_passLoHz) && !std::isnan(_passHiHz)) {
        CGFloat x0 = [self xForHz:_passLoHz], x1 = [self xForHz:_passHiHz];
        [[NSColor colorWithRed:1 green:1 blue:1 alpha:0.07] setFill];
        NSRectFillUsingOperation(NSMakeRect(MIN(x0, x1), 0, fabs(x1 - x0), specH), NSCompositingOperationSourceOver);
        [[NSColor colorWithRed:1 green:1 blue:1 alpha:0.25] setFill];
        NSRectFillUsingOperation(NSMakeRect(MIN(x0, x1), specH + axisH, 1, wfR.size.height), NSCompositingOperationSourceOver);
        NSRectFillUsingOperation(NSMakeRect(MAX(x0, x1), specH + axisH, 1, wfR.size.height), NSCompositingOperationSourceOver);
    }
    if (!std::isnan(_markerHz)) {
        CGFloat x = floor([self xForHz:_markerHz]) + 0.5;
        [[NSColor colorWithRed:1 green:0.25 blue:0.25 alpha:0.9] setFill];
        NSRectFill(NSMakeRect(x - 0.5, 0, 1.5, b.size.height));
    }

    // Hover cursor.
    if (_hoverX >= 0) {
        [[NSColor colorWithWhite:1 alpha:0.5] setFill];
        NSRectFill(NSMakeRect(floor(_hoverX), 0, 1, b.size.height));
        double hz = [self hzForX:_hoverX];
        NSString *s = _hoverLabel ? _hoverLabel(hz) : [NSString stringWithFormat:@"%.0f", hz];
        NSDictionary *a = @{NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightSemibold],
                            NSForegroundColorAttributeName : NSColor.whiteColor};
        NSSize sz = [s sizeWithAttributes:a];
        CGFloat x = _hoverX + 6;
        if (x + sz.width + 8 > b.size.width) x = _hoverX - sz.width - 14;
        NSRect r = NSMakeRect(x, 4, sz.width + 8, sz.height + 2);
        [[NSColor colorWithWhite:0 alpha:0.7] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:3 yRadius:3] fill];
        [s drawAtPoint:NSMakePoint(r.origin.x + 4, r.origin.y + 1) withAttributes:a];
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                                     NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                               owner:self
                                            userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)mouseMoved:(NSEvent *)e {
    _hoverX = [self convertPoint:e.locationInWindow fromView:nil].x;
    self.needsDisplay = YES;
}
- (void)mouseExited:(NSEvent *)e { _hoverX = -1; self.needsDisplay = YES; }

- (void)mouseDown:(NSEvent *)e {
    [self.window makeFirstResponder:self];
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    if (!NSPointInRect(p, self.bounds)) return;
    _downPoint = p;
    _dragging = NO;
    if (_onClick) _onClick([self hzForX:p.x]);
}

// Drag-to-tune only after a deliberate movement, so a jittery click doesn't retune twice.
- (void)mouseDragged:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    if (!_dragging && fabs(p.x - _downPoint.x) < 4) return;
    _dragging = YES;
    double x = fmax(0, fmin(self.bounds.size.width, p.x));
    _hoverX = x;
    if (_onClick) _onClick([self hzForX:x]);
}

- (void)scrollWheel:(NSEvent *)e {
    double dy = e.scrollingDeltaY;
    if (e.hasPreciseScrollingDeltas) {
        _scrollAccum += dy;
        int steps = (int)(_scrollAccum / 6.0);
        if (!steps) return;
        _scrollAccum -= steps * 6.0;
        if (_onScroll) _onScroll(steps);
    } else if (dy != 0 && _onScroll) {
        _onScroll(dy > 0 ? 1 : -1);
    }
}

- (void)keyDown:(NSEvent *)e {
    if (e.keyCode == 126 || e.keyCode == 124) { if (_onScroll) _onScroll(1); }
    else if (e.keyCode == 125 || e.keyCode == 123) { if (_onScroll) _onScroll(-1); }
    else [super keyDown:e];
}

@end

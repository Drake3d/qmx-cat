#import "ui/Views.h"

static const int kDigits = 8;  // up to 99.999.999 Hz

@implementation QMXFrequencyView {
    NSRect _digitRects[kDigits];
    int _hoverDigit;
    double _scrollAccum;
    NSTrackingArea *_tracking;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _fontSize = 48;
        _stepHz = 100;
        _hoverDigit = -1;
        _digitColor = [NSColor colorWithRed:0.45 green:0.9 blue:1.0 alpha:1];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

- (NSSize)intrinsicContentSize {
    NSFont *f = [self font];
    CGFloat w = [@"00.000.000" sizeWithAttributes:@{NSFontAttributeName : f}].width;
    return NSMakeSize(w + 12, ceil(_fontSize * 1.25));
}

- (NSFont *)font {
    return [NSFont monospacedDigitSystemFontOfSize:_fontSize weight:NSFontWeightMedium];
}

- (void)setHz:(long long)hz {
    if (hz == _hz) return;
    _hz = hz;
    self.needsDisplay = YES;
}
- (void)setDimmed:(BOOL)d { _dimmed = d; self.needsDisplay = YES; }
- (void)setFontSize:(CGFloat)s { _fontSize = s; [self invalidateIntrinsicContentSize]; self.needsDisplay = YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                                     NSTrackingActiveInKeyWindow
                                               owner:self
                                            userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)drawRect:(NSRect)dirty {
    NSFont *font = [self font];
    char buf[16];
    snprintf(buf, sizeof buf, "%08lld", _hz < 0 ? 0 : (_hz > 99999999 ? 99999999 : _hz));

    CGFloat digitW = [@"0" sizeWithAttributes:@{NSFontAttributeName : font}].width;
    CGFloat dotW = [@"." sizeWithAttributes:@{NSFontAttributeName : font}].width;
    CGFloat total = kDigits * digitW + 2 * dotW;
    CGFloat x = NSMaxX(self.bounds) - total - 6;
    CGFloat h = self.bounds.size.height;
    CGFloat textH = [@"0" sizeWithAttributes:@{NSFontAttributeName : font}].height;
    CGFloat y = (h - textH) / 2;

    NSColor *on = _dimmed ? [_digitColor colorWithAlphaComponent:0.55] : _digitColor;
    NSColor *off = [_digitColor colorWithAlphaComponent:0.12];
    for (int i = 0; i < kDigits; ++i) {
        NSString *d = [NSString stringWithFormat:@"%c", buf[i]];
        BOOL isLeadingZero = (i == 0 && buf[0] == '0');
        _digitRects[i] = NSMakeRect(x, 0, digitW, h);
        if (i == _hoverDigit) {
            [[_digitColor colorWithAlphaComponent:0.12] setFill];
            NSRectFillUsingOperation(NSInsetRect(_digitRects[i], 0, 4), NSCompositingOperationSourceOver);
        }
        [d drawAtPoint:NSMakePoint(x, y)
            withAttributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : isLeadingZero ? off : on}];
        x += digitW;
        if (i == 1 || i == 4) {
            [@"." drawAtPoint:NSMakePoint(x, y)
                withAttributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : on}];
            x += dotW;
        }
    }
}

- (int)digitAt:(NSPoint)p {
    for (int i = 0; i < kDigits; ++i)
        if (p.x >= NSMinX(_digitRects[i]) && p.x < NSMaxX(_digitRects[i])) return i;
    return -1;
}

static long long placeOf(int digit) {
    long long p = 1;
    for (int i = 0; i < kDigits - 1 - digit; ++i) p *= 10;
    return p;
}

- (void)applyDelta:(long long)delta {
    long long v = _hz + delta;
    if (v < 100000) v = 100000;
    if (v > 99999999) v = 99999999;
    if (v == _hz) return;
    self.hz = v;
    if (_onChange) _onChange(v);
}

- (void)mouseMoved:(NSEvent *)e {
    int d = [self digitAt:[self convertPoint:e.locationInWindow fromView:nil]];
    if (d != _hoverDigit) { _hoverDigit = d; self.needsDisplay = YES; }
}
- (void)mouseExited:(NSEvent *)e { _hoverDigit = -1; self.needsDisplay = YES; }

- (void)mouseDown:(NSEvent *)e {
    [self.window makeFirstResponder:self];
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    int d = [self digitAt:p];
    if (d < 0) return;
    [self applyDelta:(p.y < self.bounds.size.height / 2 ? 1 : -1) * placeOf(d)];
}

- (void)scrollWheel:(NSEvent *)e {
    int d = [self digitAt:[self convertPoint:e.locationInWindow fromView:nil]];
    long long place = d >= 0 ? placeOf(d) : _stepHz;
    double dy = e.scrollingDeltaY;
    if (e.hasPreciseScrollingDeltas) {
        _scrollAccum += dy;
        int steps = (int)(_scrollAccum / 6.0);
        if (steps == 0) return;
        _scrollAccum -= steps * 6.0;
        [self applyDelta:steps * place];
    } else if (dy != 0) {
        [self applyDelta:(dy > 0 ? 1 : -1) * place];
    }
}

- (void)keyDown:(NSEvent *)e {
    switch (e.keyCode) {
        case 126: [self applyDelta:_stepHz]; break;        // up
        case 125: [self applyDelta:-_stepHz]; break;       // down
        case 124: [self applyDelta:_stepHz * 10]; break;   // right
        case 123: [self applyDelta:-_stepHz * 10]; break;  // left
        default: [super keyDown:e];
    }
}

@end

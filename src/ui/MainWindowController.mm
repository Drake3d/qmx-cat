#import "ui/MainWindowController.h"

#import "ui/Views.h"

#include <algorithm>
#include <cmath>
#include <memory>
#include <string>
#include <vector>

#include "audio/AudioCapture.h"
#include "core/Bands.h"
#include "core/QmxSimulator.h"
#include "core/RadioController.h"
#include "core/SerialPort.h"
#include "dsp/Spectrum.h"

using namespace qmx;

static const int kRowCols = 1024;
static NSString *const kSimulatorItem = @"QMX Simulator (no radio)";

// QMX modes shown in the mode selector, in segment order.
static const Mode kModes[] = {Mode::LSB, Mode::USB, Mode::CW, Mode::CWR, Mode::DIGI};
static const long long kSteps[] = {1, 10, 50, 100, 500, 1000, 5000, 10000};
static const double kAudioSpans[] = {3000, 4000, 6000, 12000, 24000};
static const double kIqSpans[] = {48000, 24000, 12000, 6000, 3000};

@interface MainWindowController () <NSWindowDelegate, NSTextFieldDelegate>
@end

@implementation MainWindowController {
    std::unique_ptr<RadioController> _radio;
    std::shared_ptr<QmxSimulator> _sim;
    std::unique_ptr<AudioCapture> _audio;
    std::unique_ptr<Spectrum> _spectrum;
    std::vector<float> _db, _row, _norm;
    std::vector<AudioDevice> _audioDevices;
    NSTimer *_timer;
    bool _wasConnected;
    long long _lastRx;

    // Toolbar
    NSPopUpButton *_portPopup, *_audioPopup;
    NSButton *_connectButton;
    NSTextField *_statusLabel;
    // VFOs
    QMXFrequencyView *_freqA, *_freqB;
    NSTextField *_vfoALabel, *_vfoBLabel, *_splitBadge, *_bandLabel;
    NSSegmentedControl *_modeSeg, *_bandSeg;
    NSPopUpButton *_stepPopup;
    NSButton *_splitButton, *_txButton;
    QMXMeterView *_meter;
    NSTextField *_directEntry;
    // Waterfall + controls
    QMXWaterfallView *_waterfall;
    NSSegmentedControl *_sourceSeg;
    NSPopUpButton *_spanPopup, *_palettePopup;
    NSButton *_swapIQ, *_autoLevel;
    NSSlider *_refSlider, *_rangeSlider, *_avgSlider;
    NSTextField *_iqOffsetField, *_pitchField;
    // CW + console
    NSTextField *_cwField, *_callField, *_wpmLabel, *_rawField;
    NSStepper *_wpmStepper;
    NSTextView *_console;
    NSButton *_verbose;
}

#pragma mark - Setup

- (instancetype)init {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1280, 860)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    if ((self = [super initWithWindow:w])) {
        w.title = @"QMX CAT";
        w.minSize = NSMakeSize(1060, 700);
        w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        w.delegate = self;
        w.frameAutosaveName = @"QMXMainWindow";
        _radio = std::make_unique<RadioController>();
        _audio = std::make_unique<AudioCapture>();
        _spectrum = std::make_unique<Spectrum>(4096);
        [self registerDefaults];
        [self buildUI];
        [self refreshPorts:nil];
        [self refreshAudio];
        [self loadSettings];
        if (![w setFrameUsingName:@"QMXMainWindow"]) [w center];
        _timer = [NSTimer timerWithTimeInterval:1.0 / 30 target:self selector:@selector(tick) userInfo:nil repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
        [self log:@"QMX CAT ready. Choose the QMX serial port (or the simulator) and press Connect."];
        if ([NSProcessInfo.processInfo.arguments containsObject:@"--simulator"]) {
            [_portPopup selectItemWithTitle:kSimulatorItem];
            dispatch_async(dispatch_get_main_queue(), ^{ [self toggleConnect:nil]; });
        }
    }
    return self;
}

- (void)registerDefaults {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
        @"step" : @3, @"source" : @0, @"audioSpan" : @0, @"iqSpan" : @0, @"autoLevel" : @YES,
        @"ref" : @(-40.0), @"range" : @(60.0), @"avg" : @(0.5), @"palette" : @0,
        @"iqOffset" : @0, @"cwPitch" : @700, @"wpm" : @20, @"swapIQ" : @NO, @"call" : @"",
    }];
}

static NSTextField *label(NSString *s, CGFloat size = 12, NSColor *color = nil) {
    NSTextField *t = [NSTextField labelWithString:s];
    t.font = [NSFont systemFontOfSize:size];
    if (color) t.textColor = color;
    return t;
}

static NSButton *button(NSString *title, id target, SEL action) {
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    b.bezelStyle = NSBezelStyleRounded;
    return b;
}

static NSStackView *hstack(NSArray<NSView *> *views, CGFloat spacing = 8) {
    NSStackView *s = [NSStackView stackViewWithViews:views];
    s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    s.alignment = NSLayoutAttributeCenterY;
    s.spacing = spacing;
    return s;
}

static NSStackView *vstack(NSArray<NSView *> *views, CGFloat spacing = 6) {
    NSStackView *s = [NSStackView stackViewWithViews:views];
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    s.alignment = NSLayoutAttributeLeading;
    s.spacing = spacing;
    return s;
}

static NSView *spacer() {
    NSView *v = [NSView new];
    [v setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [v setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    return v;
}

static NSBox *panel(NSView *content) {
    NSBox *b = [NSBox new];
    b.boxType = NSBoxCustom;
    b.fillColor = [NSColor colorWithWhite:0.11 alpha:1];
    b.borderColor = [NSColor colorWithWhite:0.2 alpha:1];
    b.cornerRadius = 8;
    b.contentViewMargins = NSMakeSize(10, 8);
    b.titlePosition = NSNoTitle;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [b.contentView addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:b.contentView.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:b.contentView.trailingAnchor],
        [content.topAnchor constraintEqualToAnchor:b.contentView.topAnchor],
        [content.bottomAnchor constraintEqualToAnchor:b.contentView.bottomAnchor],
    ]];
    return b;
}

- (void)buildUI {
    NSView *root = self.window.contentView;
    __weak MainWindowController *weakSelf = self;

    // ---- Connection toolbar ----
    _portPopup = [NSPopUpButton new];
    [_portPopup.widthAnchor constraintGreaterThanOrEqualToConstant:250].active = YES;
    NSButton *refresh = button(@"↻", self, @selector(refreshPorts:));
    refresh.toolTip = @"Rescan serial ports and audio devices";
    _connectButton = button(@"Connect", self, @selector(toggleConnect:));
    _connectButton.keyEquivalent = @"";
    _audioPopup = [NSPopUpButton new];
    _audioPopup.target = self;
    _audioPopup.action = @selector(audioChanged:);
    [_audioPopup.widthAnchor constraintGreaterThanOrEqualToConstant:220].active = YES;
    _statusLabel = label(@"Not connected", 12, NSColor.secondaryLabelColor);
    _statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_statusLabel setContentCompressionResistancePriority:200 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *toolbar = hstack(@[ label(@"CAT port"), _portPopup, refresh, _connectButton, label(@"   Audio"),
                                     _audioPopup, spacer(), _statusLabel ]);

    // ---- VFO panel ----
    _freqA = [[QMXFrequencyView alloc] initWithFrame:NSZeroRect];
    _freqA.fontSize = 64;
    _freqA.onChange = ^(long long hz) { [weakSelf userTunedA:hz]; };
    _freqB = [[QMXFrequencyView alloc] initWithFrame:NSZeroRect];
    _freqB.fontSize = 26;
    _freqB.digitColor = [NSColor colorWithRed:1 green:0.75 blue:0.3 alpha:1];
    _freqB.onChange = ^(long long hz) { [weakSelf userTunedB:hz]; };
    _vfoALabel = label(@"VFO A  RX", 11, NSColor.secondaryLabelColor);
    _vfoBLabel = label(@"VFO B", 11, NSColor.secondaryLabelColor);
    _splitBadge = label(@"SPLIT", 11, NSColor.systemOrangeColor);
    _splitBadge.font = [NSFont boldSystemFontOfSize:11];
    _bandLabel = label(@"", 13, NSColor.secondaryLabelColor);
    _directEntry = [NSTextField textFieldWithString:@""];
    _directEntry.placeholderString = @"Enter kHz";
    _directEntry.target = self;
    _directEntry.action = @selector(directEntry:);
    [_directEntry.widthAnchor constraintEqualToConstant:90].active = YES;
    NSStackView *vfoBox = vstack(@[
        hstack(@[ _vfoALabel, _bandLabel, spacer(), _directEntry ]), _freqA,
        hstack(@[ _vfoBLabel, _freqB, _splitBadge ], 6)
    ], 2);
    [vfoBox.widthAnchor constraintGreaterThanOrEqualToConstant:420].active = YES;

    // ---- Mode / step / VFO ops ----
    _modeSeg = [NSSegmentedControl segmentedControlWithLabels:@[ @"LSB", @"USB", @"CW", @"CW-R", @"DIGI" ]
                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                       target:self
                                                       action:@selector(modeChanged:)];
    _stepPopup = [NSPopUpButton new];
    for (long long s : kSteps)
        [_stepPopup addItemWithTitle:s >= 1000 ? [NSString stringWithFormat:@"%lld kHz", s / 1000]
                                               : [NSString stringWithFormat:@"%lld Hz", s]];
    _stepPopup.target = self;
    _stepPopup.action = @selector(stepChanged:);
    _splitButton = [NSButton buttonWithTitle:@"Split" target:self action:@selector(splitToggled:)];
    [_splitButton setButtonType:NSButtonTypePushOnPushOff];
    _splitButton.bezelStyle = NSBezelStyleRounded;
    NSStackView *ops = vstack(@[
        hstack(@[ label(@"Mode"), _modeSeg ]),
        hstack(@[ label(@"Step"), _stepPopup, button(@"A = B", self, @selector(copyAB:)),
                  button(@"A ⇄ B", self, @selector(swapAB:)), _splitButton ]),
    ], 10);

    // ---- Meter + TX ----
    _meter = [[QMXMeterView alloc] initWithFrame:NSZeroRect];
    [_meter.widthAnchor constraintEqualToConstant:280].active = YES;
    [_meter.heightAnchor constraintEqualToConstant:46].active = YES;
    _txButton = [NSButton buttonWithTitle:@"TX" target:self action:@selector(txToggled:)];
    [_txButton setButtonType:NSButtonTypePushOnPushOff];
    _txButton.bezelStyle = NSBezelStyleRounded;
    _txButton.controlSize = NSControlSizeLarge;
    _txButton.font = [NSFont boldSystemFontOfSize:15];
    [_txButton.widthAnchor constraintEqualToConstant:90].active = YES;
    _txButton.toolTip = @"Key the transmitter (TX; / RX;)";
    NSStackView *meterBox = vstack(@[ _meter, hstack(@[ _txButton, label(@"Keys the QMX via CAT", 11, NSColor.tertiaryLabelColor) ]) ], 8);

    NSStackView *radioRow = hstack(@[ vfoBox, spacer(), ops, spacer(), meterBox ], 18);
    radioRow.alignment = NSLayoutAttributeCenterY;

    // ---- Bands ----
    NSMutableArray *bandNames = [NSMutableArray array];
    for (const auto &b : bands()) [bandNames addObject:[NSString stringWithUTF8String:b.name.c_str()]];
    _bandSeg = [NSSegmentedControl segmentedControlWithLabels:bandNames
                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                       target:self
                                                       action:@selector(bandChanged:)];
    _bandSeg.segmentDistribution = NSSegmentDistributionFillEqually;
    NSStackView *bandRow = hstack(@[ label(@"Band"), _bandSeg ]);
    [_bandSeg setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];

    // ---- Waterfall ----
    _waterfall = [[QMXWaterfallView alloc] initWithFrame:NSZeroRect];
    _waterfall.onClick = ^(double hz) { [weakSelf waterfallClicked:hz]; };
    _waterfall.onScroll = ^(double steps) { [weakSelf waterfallScrolled:steps]; };
    [_waterfall setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [_waterfall.heightAnchor constraintGreaterThanOrEqualToConstant:260].active = YES;

    _sourceSeg = [NSSegmentedControl segmentedControlWithLabels:@[ @"Audio", @"I/Q" ]
                                                   trackingMode:NSSegmentSwitchTrackingSelectOne
                                                         target:self
                                                         action:@selector(sourceChanged:)];
    _sourceSeg.toolTip = @"Audio: the QMX's demodulated USB audio. I/Q: set the QMX to I/Q mode for a ±24 kHz panadapter.";
    _spanPopup = [NSPopUpButton new];
    _spanPopup.target = self;
    _spanPopup.action = @selector(spanChanged:);
    _swapIQ = [NSButton checkboxWithTitle:@"Swap I/Q" target:self action:@selector(settingChanged:)];
    _iqOffsetField = [NSTextField textFieldWithString:@"0"];
    _iqOffsetField.toolTip = @"Offset of the I/Q centre from the dial frequency, in Hz";
    _iqOffsetField.target = self;
    _iqOffsetField.action = @selector(settingChanged:);
    [_iqOffsetField.widthAnchor constraintEqualToConstant:60].active = YES;
    _pitchField = [NSTextField textFieldWithString:@"700"];
    _pitchField.toolTip = @"CW pitch (sidetone) configured in the QMX, in Hz";
    _pitchField.target = self;
    _pitchField.action = @selector(settingChanged:);
    [_pitchField.widthAnchor constraintEqualToConstant:50].active = YES;
    _autoLevel = [NSButton checkboxWithTitle:@"Auto level" target:self action:@selector(settingChanged:)];
    _refSlider = [NSSlider sliderWithValue:-40 minValue:-140 maxValue:0 target:self action:@selector(settingChanged:)];
    _rangeSlider = [NSSlider sliderWithValue:60 minValue:20 maxValue:120 target:self action:@selector(settingChanged:)];
    _avgSlider = [NSSlider sliderWithValue:0.5 minValue:0 maxValue:0.95 target:self action:@selector(settingChanged:)];
    for (NSSlider *s in @[ _refSlider, _rangeSlider, _avgSlider ]) [s.widthAnchor constraintEqualToConstant:90].active = YES;
    _refSlider.toolTip = @"Waterfall floor (dB)";
    _rangeSlider.toolTip = @"Waterfall contrast: dynamic range (dB)";
    _avgSlider.toolTip = @"Spectrum averaging";
    _palettePopup = [NSPopUpButton new];
    [_palettePopup addItemsWithTitles:@[ @"Classic", @"Grey", @"Fire" ]];
    _palettePopup.target = self;
    _palettePopup.action = @selector(settingChanged:);
    NSStackView *wfControls = hstack(@[
        _sourceSeg, label(@"Span"), _spanPopup, _swapIQ, label(@"I/Q offset"), _iqOffsetField, label(@"CW pitch"),
        _pitchField, spacer(), _autoLevel, label(@"Floor"), _refSlider, label(@"Range"), _rangeSlider,
        label(@"Avg"), _avgSlider, _palettePopup
    ], 6);

    // ---- CW keyer ----
    _cwField = [NSTextField textFieldWithString:@""];
    _cwField.placeholderString = @"Type CW text, press Return to send";
    _cwField.target = self;
    _cwField.action = @selector(sendCwField:);
    _callField = [NSTextField textFieldWithString:@""];
    _callField.placeholderString = @"My call";
    _callField.target = self;
    _callField.action = @selector(settingChanged:);
    _callField.delegate = self;
    [_callField.widthAnchor constraintEqualToConstant:80].active = YES;
    _wpmStepper = [NSStepper new];
    _wpmStepper.minValue = 5;
    _wpmStepper.maxValue = 50;
    _wpmStepper.target = self;
    _wpmStepper.action = @selector(wpmChanged:);
    _wpmLabel = label(@"20 WPM");
    NSMutableArray *macroButtons = [NSMutableArray array];
    NSArray *macros = @[ @"CQ", @"Call", @"5NN", @"TU 73", @"?" ];
    for (NSUInteger i = 0; i < macros.count; ++i) {
        NSButton *b = button(macros[i], self, @selector(macro:));
        b.tag = (NSInteger)i;
        b.controlSize = NSControlSizeSmall;
        [macroButtons addObject:b];
    }
    NSStackView *macroRow = hstack(macroButtons, 4);
    [macroRow addView:_callField inGravity:NSStackViewGravityLeading];
    NSStackView *cwBox = vstack(@[
        hstack(@[ label(@"CW keyer", 12, NSColor.secondaryLabelColor), spacer(), _wpmLabel, _wpmStepper ]),
        _cwField, macroRow
    ], 6);
    [_cwField.widthAnchor constraintEqualToAnchor:cwBox.widthAnchor].active = YES;
    [cwBox.widthAnchor constraintEqualToConstant:380].active = YES;

    // ---- CAT console ----
    NSScrollView *scroll = [NSScrollView new];
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSNoBorder;
    _console = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
    _console.editable = NO;
    _console.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    _console.textColor = [NSColor colorWithWhite:0.8 alpha:1];
    _console.backgroundColor = [NSColor colorWithWhite:0.06 alpha:1];
    _console.autoresizingMask = NSViewWidthSizable;
    _console.verticallyResizable = YES;
    _console.textContainer.widthTracksTextView = YES;
    scroll.documentView = _console;
    [scroll.heightAnchor constraintEqualToConstant:84].active = YES;
    _rawField = [NSTextField textFieldWithString:@""];
    _rawField.placeholderString = @"Raw CAT command, e.g. FA; or MD3;";
    _rawField.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    _rawField.target = self;
    _rawField.action = @selector(sendRaw:);
    _verbose = [NSButton checkboxWithTitle:@"Show polling" target:self action:@selector(verboseChanged:)];
    NSStackView *consoleBox = vstack(@[ scroll, hstack(@[ _rawField, _verbose ]) ], 4);
    [scroll.widthAnchor constraintEqualToAnchor:consoleBox.widthAnchor].active = YES;
    [_rawField setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView *bottomRow = hstack(@[ panel(cwBox), panel(consoleBox) ], 10);
    bottomRow.alignment = NSLayoutAttributeTop;
    bottomRow.distribution = NSStackViewDistributionFill;

    // ---- Assemble ----
    NSBox *radioPanel = panel(vstack(@[ radioRow, bandRow ], 10));
    NSStackView *main = vstack(@[ toolbar, radioPanel, _waterfall, wfControls, bottomRow ], 10);
    main.alignment = NSLayoutAttributeLeading;
    main.edgeInsets = NSEdgeInsetsMake(12, 14, 12, 14);
    main.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:main];
    [NSLayoutConstraint activateConstraints:@[
        [main.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [main.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [main.topAnchor constraintEqualToAnchor:root.topAnchor],
        [main.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
    ]];
    CGFloat inset = 28;
    for (NSView *v in @[ toolbar, radioPanel, _waterfall, wfControls, bottomRow ])
        [v.widthAnchor constraintEqualToAnchor:main.widthAnchor constant:-inset].active = YES;
    [radioRow.widthAnchor constraintEqualToAnchor:radioPanel.widthAnchor constant:-20].active = YES;
    [bandRow.widthAnchor constraintEqualToAnchor:radioPanel.widthAnchor constant:-20].active = YES;

    [self setControlsEnabled:NO];
}

#pragma mark - Settings

- (void)loadSettings {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [_stepPopup selectItemAtIndex:[d integerForKey:@"step"]];
    _sourceSeg.selectedSegment = [d integerForKey:@"source"];
    _autoLevel.state = [d boolForKey:@"autoLevel"] ? NSControlStateValueOn : NSControlStateValueOff;
    _refSlider.doubleValue = [d doubleForKey:@"ref"];
    _rangeSlider.doubleValue = [d doubleForKey:@"range"];
    _avgSlider.doubleValue = [d doubleForKey:@"avg"];
    [_palettePopup selectItemAtIndex:[d integerForKey:@"palette"]];
    _iqOffsetField.stringValue = [NSString stringWithFormat:@"%ld", (long)[d integerForKey:@"iqOffset"]];
    _pitchField.stringValue = [NSString stringWithFormat:@"%ld", (long)[d integerForKey:@"cwPitch"]];
    _swapIQ.state = [d boolForKey:@"swapIQ"] ? NSControlStateValueOn : NSControlStateValueOff;
    _callField.stringValue = [d stringForKey:@"call"] ?: @"";
    _wpmStepper.integerValue = [d integerForKey:@"wpm"];
    _wpmLabel.stringValue = [NSString stringWithFormat:@"%ld WPM", (long)_wpmStepper.integerValue];
    [self rebuildSpanPopup];
    [self stepChanged:nil];
    [self applyDisplaySettings];
}

- (void)saveSettings {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setInteger:_stepPopup.indexOfSelectedItem forKey:@"step"];
    [d setInteger:_sourceSeg.selectedSegment forKey:@"source"];
    [d setBool:_autoLevel.state == NSControlStateValueOn forKey:@"autoLevel"];
    [d setDouble:_refSlider.doubleValue forKey:@"ref"];
    [d setDouble:_rangeSlider.doubleValue forKey:@"range"];
    [d setDouble:_avgSlider.doubleValue forKey:@"avg"];
    [d setInteger:_palettePopup.indexOfSelectedItem forKey:@"palette"];
    [d setInteger:_iqOffsetField.integerValue forKey:@"iqOffset"];
    [d setInteger:MAX(200, MIN(1200, _pitchField.integerValue)) forKey:@"cwPitch"];
    [d setBool:_swapIQ.state == NSControlStateValueOn forKey:@"swapIQ"];
    [d setObject:_callField.stringValue forKey:@"call"];
    [d setInteger:_wpmStepper.integerValue forKey:@"wpm"];
    [d setInteger:_spanPopup.indexOfSelectedItem forKey:[self isIQ] ? @"iqSpan" : @"audioSpan"];
    if (_portPopup.titleOfSelectedItem) [d setObject:_portPopup.titleOfSelectedItem forKey:@"port"];
    NSInteger ai = _audioPopup.indexOfSelectedItem - 1;
    if (ai >= 0 && ai < (NSInteger)_audioDevices.size())
        [d setObject:[NSString stringWithUTF8String:_audioDevices[ai].uid.c_str()] forKey:@"audioUID"];
}

- (BOOL)isIQ { return _sourceSeg.selectedSegment == 1; }
- (long long)stepHz { return kSteps[MAX(0, MIN(7, _stepPopup.indexOfSelectedItem))]; }
- (int)cwPitch { return (int)MAX(200, MIN(1200, _pitchField.integerValue)); }

- (void)rebuildSpanPopup {
    [_spanPopup removeAllItems];
    BOOL iq = [self isIQ];
    for (double s : (iq ? std::vector<double>(std::begin(kIqSpans), std::end(kIqSpans))
                        : std::vector<double>(std::begin(kAudioSpans), std::end(kAudioSpans))))
        [_spanPopup addItemWithTitle:[NSString stringWithFormat:@"%g kHz", s / 1000]];
    [_spanPopup selectItemAtIndex:[NSUserDefaults.standardUserDefaults integerForKey:iq ? @"iqSpan" : @"audioSpan"]];
    _swapIQ.enabled = iq;
    _iqOffsetField.enabled = iq;
}

- (void)applyDisplaySettings {
    _refSlider.enabled = _autoLevel.state != NSControlStateValueOn;
    _spectrum->setAveraging((float)_avgSlider.doubleValue);
    _waterfall.palette = _palettePopup.indexOfSelectedItem;
    if (_sim) _sim->setIqMode([self isIQ]);
}

#pragma mark - Ports & audio

- (void)refreshPorts:(id)sender {
    NSString *prev = _portPopup.titleOfSelectedItem ?: [NSUserDefaults.standardUserDefaults stringForKey:@"port"];
    [_portPopup removeAllItems];
    for (const auto &p : SerialPort::listPorts()) [_portPopup addItemWithTitle:[NSString stringWithUTF8String:p.c_str()]];
    [_portPopup addItemWithTitle:kSimulatorItem];
    if (prev && [_portPopup itemWithTitle:prev]) [_portPopup selectItemWithTitle:prev];
    else if (_portPopup.numberOfItems > 1 && [_portPopup.itemArray[0].title containsString:@"usbmodem"])
        [_portPopup selectItemAtIndex:0];
    else [_portPopup selectItemWithTitle:kSimulatorItem];
    if (sender) [self refreshAudio];
}

- (void)refreshAudio {
    NSString *prevUID = [NSUserDefaults.standardUserDefaults stringForKey:@"audioUID"];
    _audioDevices = AudioCapture::listInputDevices();
    [_audioPopup removeAllItems];
    [_audioPopup addItemWithTitle:@"No audio (CAT only)"];
    NSInteger select = 0;
    for (size_t i = 0; i < _audioDevices.size(); ++i) {
        const auto &d = _audioDevices[i];
        NSString *t = [NSString stringWithFormat:@"%s (%d ch)", d.name.c_str(), d.inputChannels];
        [_audioPopup addItemWithTitle:t];
        NSString *uid = [NSString stringWithUTF8String:d.uid.c_str()];
        if (prevUID && [uid isEqualToString:prevUID]) select = (NSInteger)i + 1;
        if (!prevUID && select == 0 && d.name.find("QMX") != std::string::npos) select = (NSInteger)i + 1;
    }
    [_audioPopup selectItemAtIndex:select];
}

- (BOOL)usingSimulator { return [_portPopup.titleOfSelectedItem isEqualToString:kSimulatorItem]; }

- (void)startAudio {
    _audio->stop();
    if (_sim) _sim->stopAudio();
    _spectrum->clear();
    [_waterfall clear];
    Spectrum *sp = _spectrum.get();
    AudioSink sink = [sp](const float *d, size_t n) { sp->push(d, n); };
    if (_sim) {
        _sim->startAudio(sink, [self isIQ]);
        [self log:@"Audio: simulated QMX stream"];
        return;
    }
    NSInteger ai = _audioPopup.indexOfSelectedItem - 1;
    if (ai < 0 || ai >= (NSInteger)_audioDevices.size()) {
        [self log:@"Audio: none selected - waterfall idle"];
        return;
    }
    std::string err;
    if (_audio->start(_audioDevices[ai].uid, sink, err))
        [self log:[NSString stringWithFormat:@"Audio: capturing from %s", _audioDevices[ai].name.c_str()]];
    else
        [self log:[NSString stringWithFormat:@"Audio error: %s", err.c_str()]];
}

- (void)audioChanged:(id)sender {
    [self saveSettings];
    if (_radio->snapshot().connected) [self startAudio];
}

- (void)toggleConnect:(id)sender {
    if (_radio->snapshot().connected) {
        [self disconnect];
        return;
    }
    [self saveSettings];
    if ([self usingSimulator]) {
        _sim = std::make_shared<QmxSimulator>();
        _radio->connectSimulator(_sim);
    } else {
        std::string err;
        NSString *port = _portPopup.titleOfSelectedItem;
        if (!port || !_radio->connectSerial(port.UTF8String, err)) {
            [self log:[NSString stringWithFormat:@"Connect failed: %s", err.c_str()]];
            NSAlert *a = [NSAlert new];
            a.messageText = @"Could not open the CAT port";
            a.informativeText = [NSString stringWithUTF8String:err.c_str()];
            [a beginSheetModalForWindow:self.window completionHandler:nil];
            return;
        }
    }
    _radio->setVerboseLog(_verbose.state == NSControlStateValueOn);
    _wasConnected = true;
    _connectButton.title = @"Disconnect";
    _portPopup.enabled = NO;
    [self setControlsEnabled:YES];
    [self startAudio];
}

- (void)disconnect {
    _radio->disconnect();
    _audio->stop();
    if (_sim) _sim->stopAudio();
    _sim.reset();
    _wasConnected = false;
    _connectButton.title = @"Connect";
    _portPopup.enabled = YES;
    _txButton.state = NSControlStateValueOff;
    [self setControlsEnabled:NO];
    _statusLabel.stringValue = @"Not connected";
}

- (void)shutdown {
    [_timer invalidate];
    [self saveSettings];
    [self disconnect];
}

- (void)windowWillClose:(NSNotification *)n { [self shutdown]; }

- (void)setControlsEnabled:(BOOL)on {
    for (NSControl *c in @[ _modeSeg, _bandSeg, _splitButton, _txButton, _cwField, _rawField, _wpmStepper, _directEntry ])
        c.enabled = on;
}

#pragma mark - Tuning

- (void)userTunedA:(long long)hz {
    _radio->setFreqA(hz);
}
- (void)userTunedB:(long long)hz {
    _radio->setFreqB(hz);
}

- (void)tuneRx:(long long)hz {
    hz = std::max(100000LL, std::min(99999999LL, hz));
    _radio->setRxFrequency(hz);
}

- (void)directEntry:(id)sender {
    double v = _directEntry.doubleValue;
    if (v <= 0) return;
    long long hz = v < 100 ? (long long)llround(v * 1e6)       // MHz
                           : (long long)llround(v * 1e3);      // kHz
    [self tuneRx:hz];
    _directEntry.stringValue = @"";
    [self.window makeFirstResponder:_freqA];
}

- (void)stepChanged:(id)sender {
    _freqA.stepHz = _freqB.stepHz = [self stepHz];
    if (sender) [self saveSettings];
}

- (void)modeChanged:(id)sender {
    NSInteger i = _modeSeg.selectedSegment;
    if (i >= 0 && i < 5) _radio->setMode(kModes[i]);
}

- (void)bandChanged:(id)sender {
    NSInteger i = _bandSeg.selectedSegment;
    if (i < 0) return;
    RadioState st = _radio->snapshot();
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *stack = [[d dictionaryForKey:@"bandStack"] mutableCopy] ?: [NSMutableDictionary dictionary];

    // Remember where we were on the current band.
    int cur = bandIndexFor(st.rxFreq());
    if (cur >= 0)
        stack[[NSString stringWithUTF8String:bands()[cur].name.c_str()]] =
            @{@"f" : @(st.rxFreq()), @"m" : @((int)st.mode)};

    const Band &b = bands()[i];
    NSDictionary *saved = stack[[NSString stringWithUTF8String:b.name.c_str()]];
    Mode m = st.mode;
    long long f;
    if (saved) {
        f = [saved[@"f"] longLongValue];
        m = modeFromCat([saved[@"m"] intValue]);
    } else {
        if (m == Mode::LSB || m == Mode::USB) m = defaultSsbMode(b.cwHz);
        if (m == Mode::Unknown) m = Mode::CW;
        f = defaultFreqFor(b, m);
    }
    [d setObject:stack forKey:@"bandStack"];
    [self tuneRx:f];
    if (m != Mode::Unknown && m != st.mode) _radio->setMode(m);
}

- (void)copyAB:(id)sender { _radio->copyAtoB(); }
- (void)swapAB:(id)sender { _radio->swapAB(); }
- (void)splitToggled:(id)sender { _radio->setSplit(_splitButton.state == NSControlStateValueOn); }

- (void)txToggled:(id)sender {
    BOOL on = _txButton.state == NSControlStateValueOn;
    _radio->setTx(on);
    [self log:on ? @"TX ON" : @"TX off"];
}

#pragma mark - Waterfall interaction

// Display units: audio mode = audio Hz (0..span); I/Q mode = RF Hz.
- (void)waterfallClicked:(double)hz {
    RadioState st = _radio->snapshot();
    if (!st.connected) return;
    long long rx = st.rxFreq();
    long long target;
    if ([self isIQ]) {
        target = (long long)llround(hz);
        if (st.mode == Mode::USB || st.mode == Mode::DIGI) target -= 1500;   // centre signal in passband
        else if (st.mode == Mode::LSB) target += 1500;
    } else {
        int pitch = [self cwPitch];
        switch (st.mode) {
            case Mode::CW: target = rx + (long long)llround(hz - pitch); break;
            case Mode::CWR: target = rx - (long long)llround(hz - pitch); break;
            case Mode::LSB: target = rx - (long long)llround(hz - 1500); break;
            default: target = rx + (long long)llround(hz - 1500); break;
        }
    }
    long long snap = (st.mode == Mode::CW || st.mode == Mode::CWR) ? 10 : std::max(10LL, std::min(100LL, [self stepHz]));
    target = (target + snap / 2) / snap * snap;
    [self tuneRx:target];
}

- (void)waterfallScrolled:(double)steps {
    RadioState st = _radio->snapshot();
    if (!st.connected) return;
    long long step = [self stepHz];
    long long f = (st.rxFreq() / step) * step + (long long)steps * step;
    [self tuneRx:f];
}

- (void)sourceChanged:(id)sender {
    [self saveSettings];
    [self rebuildSpanPopup];
    [self applyDisplaySettings];
    [_waterfall clear];
    if (_radio->snapshot().connected) [self startAudio];
}

- (void)spanChanged:(id)sender {
    [NSUserDefaults.standardUserDefaults setInteger:_spanPopup.indexOfSelectedItem
                                             forKey:[self isIQ] ? @"iqSpan" : @"audioSpan"];
    [_waterfall clear];
}

- (void)settingChanged:(id)sender {
    [self applyDisplaySettings];
    [self saveSettings];
}

#pragma mark - CW & console

- (void)wpmChanged:(id)sender {
    _wpmLabel.stringValue = [NSString stringWithFormat:@"%ld WPM", (long)_wpmStepper.integerValue];
    _radio->setKeyerWpm((int)_wpmStepper.integerValue);
    [self saveSettings];
}

- (void)sendCwField:(id)sender {
    NSString *t = _cwField.stringValue;
    if (t.length == 0) return;
    _radio->sendCw(t.UTF8String);
    _cwField.stringValue = @"";
}

- (void)macro:(NSButton *)sender {
    NSString *call = _callField.stringValue.length ? _callField.stringValue.uppercaseString : @"N0CALL";
    NSString *text;
    switch (sender.tag) {
        case 0: text = [NSString stringWithFormat:@"CQ CQ DE %@ %@ K", call, call]; break;
        case 1: text = call; break;
        case 2: text = @"5NN"; break;
        case 3: text = @"TU 73"; break;
        default: text = @"?"; break;
    }
    _radio->sendCw(text.UTF8String);
}

- (void)sendRaw:(id)sender {
    NSString *t = _rawField.stringValue;
    if (t.length == 0) return;
    _radio->sendRaw(t.uppercaseString.UTF8String);
    _rawField.stringValue = @"";
}

- (void)verboseChanged:(id)sender { _radio->setVerboseLog(_verbose.state == NSControlStateValueOn); }

- (void)controlTextDidEndEditing:(NSNotification *)n {
    if (n.object == _callField) [self saveSettings];
}

- (void)log:(NSString *)line {
    static NSDateFormatter *fmt;
    if (!fmt) {
        fmt = [NSDateFormatter new];
        fmt.dateFormat = @"HH:mm:ss";
    }
    NSString *s = [NSString stringWithFormat:@"%@  %@\n", [fmt stringFromDate:[NSDate date]], line];
    NSColor *c = [line hasPrefix:@">"] ? [NSColor colorWithRed:0.5 green:0.85 blue:1 alpha:1]
               : [line hasPrefix:@"<"] ? [NSColor colorWithRed:0.6 green:1 blue:0.6 alpha:1]
               : ([line containsString:@"ERROR"] || [line containsString:@"error"] || [line containsString:@"failed"])
                   ? NSColor.systemRedColor
                   : [NSColor colorWithWhite:0.8 alpha:1];
    NSAttributedString *a = [[NSAttributedString alloc]
        initWithString:s
            attributes:@{NSForegroundColorAttributeName : c, NSFontAttributeName : _console.font}];
    NSTextStorage *ts = _console.textStorage;
    [ts appendAttributedString:a];
    if (ts.length > 60000) [ts deleteCharactersInRange:NSMakeRange(0, ts.length - 50000)];
    [_console scrollToEndOfDocument:nil];
}

#pragma mark - Refresh loop

- (void)tick {
    for (const auto &l : _radio->drainLog()) [self log:[NSString stringWithUTF8String:l.c_str()]];
    RadioState st = _radio->snapshot();

    if (_wasConnected && !st.connected) {
        [self log:@"Link lost"];
        [self disconnect];
        if (!st.lastError.empty())
            _statusLabel.stringValue = [NSString stringWithUTF8String:st.lastError.c_str()];
        return;
    }
    if (st.connected) [self updateRadioUI:st];
    [self updateWaterfall:st];
}

- (void)updateRadioUI:(const RadioState &)st {
    _freqA.hz = st.freqA;
    _freqB.hz = st.freqB;
    _freqA.dimmed = st.rxVfo != 0;
    _freqB.dimmed = st.rxVfo == 0;
    _vfoALabel.stringValue = st.rxVfo == 0 ? (st.split ? @"VFO A  RX" : @"VFO A  RX/TX") : (st.split ? @"VFO A  TX" : @"VFO A");
    _vfoBLabel.stringValue = st.rxVfo == 1 ? @"VFO B  RX" : (st.split ? @"VFO B  TX" : @"VFO B");
    _splitBadge.hidden = !st.split;
    _splitButton.state = st.split ? NSControlStateValueOn : NSControlStateValueOff;

    NSInteger mi = -1;
    for (int i = 0; i < 5; ++i)
        if (kModes[i] == st.mode) mi = i;
    if (_modeSeg.selectedSegment != mi) _modeSeg.selectedSegment = mi;

    int bi = bandIndexFor(st.rxFreq());
    if (_bandSeg.selectedSegment != bi) _bandSeg.selectedSegment = bi;
    _bandLabel.stringValue = bi >= 0 ? [NSString stringWithFormat:@"%s  %s", bands()[bi].name.c_str(), modeName(st.mode)]
                                     : [NSString stringWithFormat:@"out of band  %s", modeName(st.mode)];

    _meter.value = st.sMeter;
    _meter.transmitting = st.tx;
    _txButton.state = st.tx ? NSControlStateValueOn : NSControlStateValueOff;
    _txButton.bezelColor = st.tx ? NSColor.systemRedColor : nil;
    if (st.keyerWpm > 0 && _wpmStepper.integerValue != st.keyerWpm) {
        _wpmStepper.integerValue = st.keyerWpm;
        _wpmLabel.stringValue = [NSString stringWithFormat:@"%d WPM", st.keyerWpm];
    }
    NSString *id = st.radioId == "020" ? @"TS-480 protocol (QMX)"
                                       : (st.radioId.empty() ? @"" : [NSString stringWithFormat:@"ID %s", st.radioId.c_str()]);
    NSString *err = st.lastError.empty() ? @"" : [NSString stringWithFormat:@"  ·  %s", st.lastError.c_str()];
    _statusLabel.stringValue = [NSString stringWithFormat:@"● %s  %@%@", st.port.c_str(), id, err];
    _statusLabel.textColor = st.lastError.empty() ? NSColor.systemGreenColor : NSColor.systemOrangeColor;
}

- (void)updateWaterfall:(const RadioState &)st {
    const BOOL iq = [self isIQ];
    if (!_spectrum->compute(iq, _swapIQ.state == NSControlStateValueOn, _db)) return;

    const double binHz = _spectrum->binHz();
    const int n = (int)_db.size();
    const long long rx = st.rxFreq();
    const int pitch = [self cwPitch];
    NSInteger si = MAX(0, _spanPopup.indexOfSelectedItem);
    double lo, hi, specStart;  // specStart = display-unit frequency of bin 0

    if (iq) {
        double span = kIqSpans[MIN(si, 4)];
        double centre = (double)rx + _iqOffsetField.doubleValue;    // where the I/Q spectrum is centred
        specStart = centre - (n / 2) * binHz;
        double viewC = span >= 48000 ? centre : (double)rx;          // zoomed: follow the dial
        lo = viewC - span / 2;
        hi = viewC + span / 2;
        _waterfall.markerHz = rx;
        switch (st.mode) {
            case Mode::LSB: _waterfall.passLoHz = rx - 2700; _waterfall.passHiHz = rx - 300; break;
            case Mode::CW:
            case Mode::CWR: _waterfall.passLoHz = rx - 250; _waterfall.passHiHz = rx + 250; break;
            default: _waterfall.passLoHz = rx + 300; _waterfall.passHiHz = rx + 2700; break;
        }
        _waterfall.axisLabel = ^NSString *(double hz) { return [NSString stringWithFormat:@"%.3f", hz / 1000.0]; };
        _waterfall.hoverLabel = ^NSString *(double hz) { return [NSString stringWithFormat:@"%.3f kHz", hz / 1000.0]; };
    } else {
        lo = 0;
        hi = kAudioSpans[MIN(si, 4)];
        specStart = 0;
        BOOL cw = st.mode == Mode::CW || st.mode == Mode::CWR;
        _waterfall.markerHz = cw ? pitch : NAN;
        _waterfall.passLoHz = cw ? pitch - 250 : 300;
        _waterfall.passHiHz = cw ? pitch + 250 : 2700;
        Mode m = st.mode;
        _waterfall.axisLabel = ^NSString *(double hz) { return [NSString stringWithFormat:@"%.1fk", hz / 1000.0]; };
        _waterfall.hoverLabel = ^NSString *(double hz) {
            double rf;
            switch (m) {
                case Mode::LSB: rf = rx - hz; break;
                case Mode::CW: rf = rx + hz - pitch; break;
                case Mode::CWR: rf = rx - hz + pitch; break;
                default: rf = rx + hz; break;
            }
            return [NSString stringWithFormat:@"%.0f Hz  ·  %.3f kHz", hz, rf / 1000.0];
        };
    }
    // Keep waterfall history aligned with the axis when the view moves.
    if (iq && _lastRx && _waterfall.hiHz > _waterfall.loHz && fabs((hi - lo) - (_waterfall.hiHz - _waterfall.loHz)) < 1) {
        double shift = (lo - _waterfall.loHz) / ((hi - lo) / kRowCols);
        [_waterfall shiftColumns:(int)lround(shift)];
    }
    _lastRx = rx;
    _waterfall.loHz = lo;
    _waterfall.hiHz = hi;

    // Resample bins onto display columns (peak of the bins under each column).
    _row.assign(kRowCols, -200.0f);
    const double colHz = (hi - lo) / kRowCols;
    for (int c = 0; c < kRowCols; ++c) {
        double f0 = lo + c * colHz, f1 = f0 + colHz;
        int b0 = (int)floor((f0 - specStart) / binHz), b1 = (int)ceil((f1 - specStart) / binHz);
        if (b1 <= b0) b1 = b0 + 1;
        float v = -200.0f;
        for (int b = std::max(0, b0); b < std::min(n, b1); ++b) v = std::max(v, _db[b]);
        _row[c] = v;
    }

    // Levels: auto puts the floor just under the noise.
    double range = _rangeSlider.doubleValue;
    double floorDb = _refSlider.doubleValue;
    if (_autoLevel.state == NSControlStateValueOn) {
        std::vector<float> valid;
        valid.reserve(kRowCols);
        for (float v : _row)
            if (v > -199) valid.push_back(v);
        if (!valid.empty()) {
            std::nth_element(valid.begin(), valid.begin() + valid.size() / 5, valid.end());
            static double smooth = -100;
            double nf = valid[valid.size() / 5];
            smooth = smooth < -150 || fabs(nf - smooth) > 30 ? nf : 0.9 * smooth + 0.1 * nf;
            floorDb = smooth - 4;
            _refSlider.doubleValue = floorDb;
        }
    }
    _norm.resize(kRowCols);
    for (int c = 0; c < kRowCols; ++c)
        _norm[c] = _row[c] <= -199 ? 0.0f : (float)((_row[c] - floorDb) / range);
    [_waterfall addRow:_norm.data() count:kRowCols];
}

@end

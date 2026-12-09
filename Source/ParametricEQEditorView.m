// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import "ParametricEQEditorView.h"
#import "ParametricEQView.h"


static const CGFloat sMargin        = 12;
static const CGFloat sTopBarHeight  = 44;
static const CGFloat sBannerHeight  = 54;
static const CGFloat sStatusHeight  = 24;
static const CGFloat sInspectorHeight = 50;

// Gain a point gets when "Cut It" is clicked in find mode
static const float sFindCutGain = -6;

// Width of the band used to find a sound
static const float sFindQ = 6;


#pragma mark - Hold Button

// Calls its handler with YES while pressed and NO when released
@interface ParametricEQHoldButton : NSButton
@property (nonatomic, copy) void (^holdHandler)(BOOL held);
@end


@implementation ParametricEQHoldButton

- (void) mouseDown:(NSEvent *)event
{
    if (_holdHandler) _holdHandler(YES);
    [self highlight:YES];

    // Track until the mouse goes up, wherever it is
    while (1) {
        NSEvent *next = [[self window] nextEventMatchingMask:NSEventMaskLeftMouseUp | NSEventMaskLeftMouseDragged];
        if ([next type] == NSEventTypeLeftMouseUp) break;
    }

    [self highlight:NO];
    if (_holdHandler) _holdHandler(NO);
}

@end


#pragma mark - Editor

@interface ParametricEQEditorView () <ParametricEQViewDelegate>
@end


@implementation ParametricEQEditorView {
    NSView *_topBar;
    NSPopUpButton *_startingPointsButton;
    NSButton *_findButton;
    ParametricEQHoldButton *_compareButton;

    NSView *_banner;
    NSImageView *_bannerIcon;
    NSTextField *_bannerLabel;
    NSButton *_bannerSuggestionButton;
    NSButton *_bannerCancelButton;
    NSButton *_bannerCutButton;

    NSTextField *_statusLabel;
    NSBox *_separator;

    NSView *_inspector;
    NSStackView *_inspectorStack;
    NSTextField *_noSelectionLabel;
    NSTextField *_bandBadge;
    NSPopUpButton *_typePopUp;
    NSTextField *_frequencyField;
    NSTextField *_gainField;
    NSTextField *_widthLabel;
    NSSlider *_widthSlider;
    NSTextField *_widthValueLabel;
    NSButton *_onCheckbox;
    NSButton *_listenButton;
    NSButton *_removeButton;

    // Find mode
    NSInteger _findBandIndex;     // -1 when not finding
    NSArray  *_bandsBeforeFind;
    double    _suggestedFrequency;

    BOOL _comparing;
    BOOL _sliderEditing;

    NSString *_flashMessage;
    NSTimer  *_flashTimer;
}


- (instancetype) initWithFrame:(NSRect)frameRect
{
    if ((self = [super initWithFrame:frameRect])) {
        _findBandIndex = -1;
        _suggestedFrequency = NAN;

        [self _buildTopBar];
        [self _buildBanner];

        _graphView = [[ParametricEQView alloc] initWithFrame:CGRectZero];
        [_graphView setDelegate:self];
        [self addSubview:_graphView];

        _statusLabel = [self _makeLabel:@"" size:11];
        [_statusLabel setTextColor:[NSColor secondaryLabelColor]];
        [[_statusLabel cell] setLineBreakMode:NSLineBreakByTruncatingTail];
        [self addSubview:_statusLabel];

        _separator = [[NSBox alloc] initWithFrame:CGRectZero];
        [_separator setBoxType:NSBoxSeparator];
        [self addSubview:_separator];

        [self _buildInspector];
        [self _updateAll];
    }

    return self;
}


- (void) dealloc
{
    [_flashTimer invalidate];
}


#pragma mark - Building

- (NSTextField *) _makeLabel:(NSString *)string size:(CGFloat)size
{
    NSTextField *label = [NSTextField labelWithString:string];
    [label setFont:[NSFont systemFontOfSize:size]];
    return label;
}


- (NSButton *) _makeButton:(NSString *)title symbol:(NSString *)symbol action:(SEL)action
{
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];

    if (symbol) {
        [button setImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]];
        [button setImagePosition:NSImageLeading];
    }

    return button;
}


- (void) _buildTopBar
{
    _startingPointsButton = [[NSPopUpButton alloc] initWithFrame:CGRectZero pullsDown:YES];
    [_startingPointsButton setTarget:self];

    NSMenu *menu = [_startingPointsButton menu];
    [menu addItemWithTitle:NSLocalizedString(@"Starting Points", nil) action:NULL keyEquivalent:@""];

    for (NSDictionary *startingPoint in [self _startingPoints]) {
        NSMenuItem *item = [menu addItemWithTitle:startingPoint[@"name"] action:@selector(_applyStartingPoint:) keyEquivalent:@""];
        [item setTarget:self];
        [item setSubtitle:startingPoint[@"subtitle"]];
        [item setRepresentedObject:startingPoint];
    }

    [_startingPointsButton setToolTip:NSLocalizedString(@"Replace all points with a common starting point. You can undo this.", nil)];

    _findButton = [self _makeButton:NSLocalizedString(@"Find a Harsh or Ringing Sound…", nil) symbol:@"waveform.badge.magnifyingglass" action:@selector(_startFinding:)];
    [_findButton setToolTip:NSLocalizedString(@"Adds a narrow point and plays only that slice of the sound, so you can sweep it to find what's bothering you.", nil)];

    _compareButton = [[ParametricEQHoldButton alloc] initWithFrame:CGRectZero];
    [_compareButton setTitle:NSLocalizedString(@"Hold to Hear Original", nil)];
    [_compareButton setImage:[NSImage imageWithSystemSymbolName:@"ear" accessibilityDescription:nil]];
    [_compareButton setImagePosition:NSImageLeading];
    [_compareButton setBezelStyle:NSBezelStylePush];
    [_compareButton setButtonType:NSButtonTypeMomentaryPushIn];
    [_compareButton setToolTip:NSLocalizedString(@"Hear the music without this equalizer while you hold the button down.", nil)];

    __weak ParametricEQEditorView *weakSelf = self;
    [_compareButton setHoldHandler:^(BOOL held) {
        [weakSelf _setComparing:held];
    }];

    NSStackView *stack = [[NSStackView alloc] initWithFrame:CGRectZero];
    [stack setOrientation:NSUserInterfaceLayoutOrientationHorizontal];
    [stack setSpacing:8];
    [stack addView:_startingPointsButton inGravity:NSStackViewGravityLeading];
    [stack addView:_findButton inGravity:NSStackViewGravityLeading];
    [stack addView:_compareButton inGravity:NSStackViewGravityTrailing];

    _topBar = stack;
    [self addSubview:_topBar];
}


- (void) _buildBanner
{
    _banner = [[NSView alloc] initWithFrame:CGRectZero];
    [_banner setWantsLayer:YES];
    [[_banner layer] setCornerRadius:8];
    [_banner setHidden:YES];

    _bannerIcon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"headphones" accessibilityDescription:nil]];
    [_bannerIcon setContentTintColor:[NSColor systemOrangeColor]];
    [_bannerIcon setSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:16 weight:NSFontWeightRegular]];

    _bannerLabel = [NSTextField wrappingLabelWithString:@""];
    [_bannerLabel setFont:[NSFont systemFontOfSize:12]];
    [_bannerLabel setMaximumNumberOfLines:2];
    [[_bannerLabel cell] setTruncatesLastVisibleLine:YES];

    _bannerSuggestionButton = [self _makeButton:@"" symbol:@"arrow.right.to.line" action:@selector(_moveToSuggestion:)];
    _bannerCancelButton = [self _makeButton:NSLocalizedString(@"Cancel", nil) symbol:nil action:@selector(_cancelFinding:)];
    [_bannerCancelButton setKeyEquivalent:@"\e"];

    _bannerCutButton = [self _makeButton:NSLocalizedString(@"Cut It", nil) symbol:@"scissors" action:@selector(_finishFinding:)];
    [_bannerCutButton setKeyEquivalent:@"\r"];

    for (NSView *view in @[ _bannerIcon, _bannerLabel, _bannerSuggestionButton, _bannerCancelButton, _bannerCutButton ]) {
        [_banner addSubview:view];
    }

    [self addSubview:_banner];
}


- (void) _buildInspector
{
    _inspector = [[NSView alloc] initWithFrame:CGRectZero];

    _noSelectionLabel = [self _makeLabel:NSLocalizedString(@"Click a point to adjust it, or double-click the graph to add one.", nil) size:12];
    [_noSelectionLabel setTextColor:[NSColor secondaryLabelColor]];
    [_noSelectionLabel setAlignment:NSTextAlignmentCenter];
    [_inspector addSubview:_noSelectionLabel];

    // The point's number in its color, matching the graph
    _bandBadge = [self _makeLabel:@"" size:11];
    [_bandBadge setFont:[NSFont systemFontOfSize:11 weight:NSFontWeightBold]];
    [_bandBadge setTextColor:[NSColor whiteColor]];
    [_bandBadge setAlignment:NSTextAlignmentCenter];
    [_bandBadge setWantsLayer:YES];
    [[_bandBadge layer] setCornerRadius:10];
    [[_bandBadge widthAnchor]  constraintEqualToConstant:20].active = YES;
    [[_bandBadge heightAnchor] constraintEqualToConstant:20].active = YES;

    _typePopUp = [[NSPopUpButton alloc] initWithFrame:CGRectZero pullsDown:NO];
    for (NSInteger type = 0; type < HugEQBandTypeCount; type++) {
        [_typePopUp addItemWithTitle:ParametricEQTypeName((HugEQBandType)type)];
        NSMenuItem *item = [_typePopUp lastItem];
        [item setTag:type];
        [item setToolTip:ParametricEQTypeDescription((HugEQBandType)type)];
    }
    [_typePopUp setTarget:self];
    [_typePopUp setAction:@selector(_changeType:)];

    NSTextField *(^makeField)(CGFloat, SEL) = ^(CGFloat width, SEL action) {
        NSTextField *field = [NSTextField textFieldWithString:@""];
        [field setAlignment:NSTextAlignmentRight];
        [field setFont:[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular]];
        [field setTarget:self];
        [field setAction:action];
        [[field cell] setSendsActionOnEndEditing:YES];
        [[field widthAnchor] constraintEqualToConstant:width].active = YES;
        return field;
    };

    _frequencyField = makeField(76, @selector(_changeFrequency:));
    [_frequencyField setToolTip:NSLocalizedString(@"Frequency. Type a value like 120, 2.5k or 8 kHz.", nil)];
    [_frequencyField setPlaceholderString:NSLocalizedString(@"Frequency", nil)];

    _gainField = makeField(66, @selector(_changeGain:));
    [_gainField setPlaceholderString:NSLocalizedString(@"Gain", nil)];
    [_gainField setToolTip:NSLocalizedString(@"How much to raise (+) or lower (−) the sound, in decibels. 6 dB is a clear change; 3 dB is subtle.", nil)];

    _widthLabel = [self _makeLabel:NSLocalizedString(@"Width", nil) size:12];
    _widthSlider = [NSSlider sliderWithValue:0.5 minValue:0 maxValue:1 target:self action:@selector(_changeWidth:)];
    [_widthSlider setContinuous:YES];
    [[_widthSlider widthAnchor] constraintEqualToConstant:90].active = YES;

    _widthValueLabel = [self _makeLabel:@"" size:11];
    [_widthValueLabel setTextColor:[NSColor secondaryLabelColor]];
    [_widthValueLabel setFont:[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular]];
    [[_widthValueLabel widthAnchor] constraintEqualToConstant:54].active = YES;

    _onCheckbox = [NSButton checkboxWithTitle:NSLocalizedString(@"On", nil) target:self action:@selector(_toggleOn:)];
    [_onCheckbox setToolTip:NSLocalizedString(@"Turn this point off to hear the difference without removing it.", nil)];

    _listenButton = [self _makeButton:NSLocalizedString(@"Listen", nil) symbol:@"headphones" action:@selector(_toggleListen:)];
    [_listenButton setButtonType:NSButtonTypePushOnPushOff];
    [_listenButton setToolTip:NSLocalizedString(@"Play only the part of the sound this point affects. You can also hold ⌥ while dragging a point.", nil)];

    _removeButton = [self _makeButton:@"" symbol:@"trash" action:@selector(_remove:)];
    [_removeButton setToolTip:NSLocalizedString(@"Remove this point", nil)];

    _inspectorStack = [NSStackView stackViewWithViews:@[
        _bandBadge, _typePopUp, _frequencyField, _gainField,
        _widthLabel, _widthSlider, _widthValueLabel,
        _onCheckbox, _listenButton, _removeButton
    ]];

    [_inspectorStack setCustomSpacing:12 afterView:_gainField];
    [_inspectorStack setCustomSpacing:2  afterView:_widthSlider];

    [_inspectorStack setTranslatesAutoresizingMaskIntoConstraints:YES];
    [_inspectorStack setSpacing:6];
    [_inspectorStack setAlignment:NSLayoutAttributeCenterY];
    [_inspectorStack setDetachesHiddenViews:YES];
    [_inspector addSubview:_inspectorStack];

    [self addSubview:_inspector];
}


#pragma mark - Layout

- (BOOL) isFlipped
{
    return NO;
}


- (void) layout
{
    [super layout];

    CGRect bounds = [self bounds];
    CGFloat width = bounds.size.width - sMargin * 2;
    CGFloat y = CGRectGetMaxY(bounds);

    y -= sTopBarHeight;
    [_topBar setFrame:CGRectMake(sMargin, y + 6, width, sTopBarHeight - 12)];

    if (![_banner isHidden]) {
        y -= sBannerHeight;
        [_banner setFrame:CGRectMake(sMargin, y + 6, width, sBannerHeight - 8)];
        [self _layoutBanner];
    }

    CGFloat inspectorY = 0;
    [_inspector setFrame:CGRectMake(sMargin, inspectorY, width, sInspectorHeight)];
    [_inspectorStack setFrame:[_inspector bounds]];

    CGRect noSelectionFrame = [_inspector bounds];
    noSelectionFrame.size.height = 20;
    noSelectionFrame.origin.y = (sInspectorHeight - 20) / 2;
    [_noSelectionLabel setFrame:noSelectionFrame];

    [_separator setFrame:CGRectMake(0, sInspectorHeight, bounds.size.width, 1)];

    CGFloat statusY = sInspectorHeight + 2;
    [_statusLabel setFrame:CGRectMake(sMargin + 2, statusY + 4, width - 4, sStatusHeight - 8)];

    CGFloat graphBottom = statusY + sStatusHeight;
    [_graphView setFrame:CGRectMake(sMargin, graphBottom, width, MAX(y - graphBottom, 40))];
}


- (void) _layoutBanner
{
    CGRect bounds = [_banner bounds];
    CGFloat midY = CGRectGetMidY(bounds);
    CGFloat x = CGRectGetMaxX(bounds) - 10;

    // Buttons from the right
    for (NSButton *button in @[ _bannerCutButton, _bannerCancelButton, _bannerSuggestionButton ]) {
        if ([button isHidden]) continue;

        CGSize size = [button fittingSize];
        x -= size.width;
        [button setFrame:CGRectMake(x, round(midY - size.height / 2), size.width, size.height)];
        x -= 8;
    }

    [_bannerIcon setFrame:CGRectMake(12, round(midY - 10), 20, 20)];

    CGFloat labelX = 40;
    CGFloat labelWidth = MAX(x - 4 - labelX, 40);
    [_bannerLabel setPreferredMaxLayoutWidth:labelWidth];

    CGFloat labelHeight = MIN([_bannerLabel fittingSize].height, bounds.size.height - 4);
    [_bannerLabel setFrame:CGRectMake(labelX, round(midY - labelHeight / 2), labelWidth, labelHeight)];
}


- (void) viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    [self _updateColors];
}


- (void) _updateColors
{
    [[self effectiveAppearance] performAsCurrentDrawingAppearance:^{
        [[self->_banner layer] setBackgroundColor:[[[NSColor systemOrangeColor] colorWithAlphaComponent:0.15] CGColor]];

        NSInteger index = [self->_graphView selectedBandIndex];
        if (index >= 0) {
            [[self->_bandBadge layer] setBackgroundColor:[[ParametricEQView colorForBandAtIndex:index] CGColor]];
        }
    }];
}


#pragma mark - Public

- (void) setUnit:(ParametricEQUnit *)unit
{
    _unit = unit;
    [_graphView setUnit:unit];
    [self _updateAll];
}


- (void) reloadData
{
    if (_findBandIndex >= 0 && [_unit bandAtIndex:_findBandIndex].mode == ParametricEQBandModeUnused) {
        [self _endFinding];
    }

    [_graphView reloadData];
    [self _updateAll];
}


- (void) setSpectrumInputLevels: (const float *) inputLevels
                   outputLevels: (const float *) outputLevels
             averageInputLevels: (const float *) averageInputLevels
{
    [_graphView setSpectrumInputLevels:inputLevels outputLevels:outputLevels];

    if (_findBandIndex >= 0) {
        [self _updateSuggestionWithAverageLevels:averageInputLevels];
    }
}


- (void) stopListening
{
    if (_findBandIndex >= 0) {
        [self _cancelFinding:nil];
    }

    if ([_unit soloBandIndex] >= 0) {
        [_unit setSoloBandIndex:-1];
    }

    if (_comparing) {
        [self _setComparing:NO];
    }

    [self _updateAll];
}


#pragma mark - Updating

- (void) _updateAll
{
    [self _updateInspector];
    [self _updateStatus];
    [self _updateColors];
}


- (void) _updateInspector
{
    NSInteger index = [_graphView selectedBandIndex];
    BOOL hasSelection = index >= 0 && _unit;

    [_inspectorStack setHidden:!hasSelection];
    [_noSelectionLabel setHidden:hasSelection];

    if (!hasSelection) return;

    ParametricEQBand band = [_unit bandAtIndex:index];
    BOOL isCut   = (band.type == HugEQBandTypeLowCut  || band.type == HugEQBandTypeHighCut);
    BOOL isShelf = (band.type == HugEQBandTypeLowShelf || band.type == HugEQBandTypeHighShelf);

    [_bandBadge setStringValue:[NSString stringWithFormat:@"%ld", (long)(index + 1)]];
    [_bandBadge setToolTip:[NSString stringWithFormat:NSLocalizedString(@"Point %ld", nil), (long)(index + 1)]];
    [_typePopUp selectItemWithTag:band.type];
    [_typePopUp setToolTip:ParametricEQTypeDescription(band.type)];

    NSWindow *window = [self window];
    if ([window firstResponder] != [_frequencyField currentEditor]) {
        [_frequencyField setStringValue:ParametricEQFormatFrequency(band.frequency)];
    }

    if ([window firstResponder] != [_gainField currentEditor]) {
        [_gainField setStringValue:ParametricEQFormatGain(band.gain)];
    }

    [_gainField setHidden:isCut];

    [_widthLabel setHidden:isCut];
    [_widthSlider setHidden:isCut];
    [_widthValueLabel setHidden:isCut];

    if (!isCut) {
        float minQ = HugEQBandGetMinQ(band.type);
        float maxQ = HugEQBandGetMaxQ(band.type);

        // Left is wide/gentle, right is narrow/steep
        double position = log(band.q / minQ) / log(maxQ / minQ);
        if (!_sliderEditing) [_widthSlider setDoubleValue:position];

        if (isShelf) {
            [_widthLabel setStringValue:NSLocalizedString(@"Slope", nil)];
            [_widthSlider setToolTip:NSLocalizedString(@"How quickly the shelf goes from no change to its full gain.", nil)];

            NSString *slope = band.q < 0.6 ? NSLocalizedString(@"Gentle", nil) :
                              band.q < 0.9 ? NSLocalizedString(@"Medium", nil) :
                                             NSLocalizedString(@"Steep", nil);
            [_widthValueLabel setStringValue:slope];

        } else {
            [_widthLabel setStringValue:NSLocalizedString(@"Width", nil)];
            [_widthSlider setToolTip:NSLocalizedString(@"How wide a range the point affects. Narrow points target one ringing note; wide ones change the overall tone.", nil)];

            double octaves = ParametricEQOctavesForQ(band.q);
            NSString *format = octaves >= 0.95 ? NSLocalizedString(@"%.1f oct", nil) : NSLocalizedString(@"%.2f oct", nil);
            [_widthValueLabel setStringValue:[NSString stringWithFormat:format, octaves]];
        }
    }

    [_onCheckbox setState:(band.mode == ParametricEQBandModeOn) ? NSControlStateValueOn : NSControlStateValueOff];
    [_listenButton setState:([_unit soloBandIndex] == index) ? NSControlStateValueOn : NSControlStateValueOff];
    [_listenButton setContentTintColor:([_unit soloBandIndex] == index) ? [NSColor systemOrangeColor] : nil];
}


- (NSString *) _rangeStringForFrequency:(double)frequency
{
    NSArray *ranges = @[ @20, @60, @250, @500, @2000, @6000, @20000 ];

    for (NSInteger i = 1; i < [ranges count]; i++) {
        if (frequency < [ranges[i] doubleValue] || i == [ranges count] - 1) {
            double low  = [ranges[i - 1] doubleValue];
            double high = [ranges[i] doubleValue];

            NSString *(^format)(double) = ^(double f) {
                return f >= 1000 ? [NSString stringWithFormat:@"%gk", f / 1000] : [NSString stringWithFormat:@"%g", f];
            };

            return [NSString stringWithFormat:NSLocalizedString(@"%@–%@ Hz", nil), format(low), format(high)];
        }
    }

    return @"";
}


- (void) _updateStatus
{
    NSString *text = nil;
    NSColor  *color = [NSColor secondaryLabelColor];

    NSInteger hoverIndex  = [_graphView hoverBandIndex];
    NSInteger soloIndex   = [_unit soloBandIndex];
    NSInteger activeIndex = [_graphView isDragging] ? [_graphView selectedBandIndex] : hoverIndex;
    double hoverFrequency = [_graphView hoverFrequency];

    if (_comparing) {
        text  = NSLocalizedString(@"Hearing the original, without this equalizer. Let go to hear it again.", nil);
        color = [NSColor systemBlueColor];

    } else if (soloIndex >= 0 && [_graphView isDragging] && activeIndex == soloIndex && _findBandIndex < 0) {
        text  = [NSString stringWithFormat:NSLocalizedString(@"Listening to point %ld only. Let go of ⌥ to hear everything.", nil), (long)(soloIndex + 1)];
        color = [NSColor systemOrangeColor];

    } else if (activeIndex >= 0 && _unit) {
        ParametricEQBand band = [_unit bandAtIndex:activeIndex];
        BOOL isCut = (band.type == HugEQBandTypeLowCut || band.type == HugEQBandTypeHighCut);

        NSString *how = isCut ?
            NSLocalizedString(@"Drag sideways to move. Hold ⌥ while dragging to listen.", nil) :
            NSLocalizedString(@"Drag to move, scroll to change the width. Hold ⌥ while dragging to listen.", nil);

        text = [NSString stringWithFormat:@"%@ %@", ParametricEQTypeDescription(band.type), how];

    } else if (_flashMessage) {
        text  = _flashMessage;
        color = [NSColor labelColor];

    } else if (_findBandIndex >= 0 && isnan(hoverFrequency)) {
        double frequency = [_unit bandAtIndex:_findBandIndex].frequency;

        text = [NSString stringWithFormat:NSLocalizedString(@"Point %ld is at %@, in the %@ range. %@", nil),
            (long)(_findBandIndex + 1),
            ParametricEQFormatFrequency(frequency),
            [ParametricEQRegionName(frequency) lowercaseString],
            ParametricEQRegionDescription(frequency)
        ];

    } else if (!isnan(hoverFrequency)) {
        text = [NSString stringWithFormat:@"%@  ·  %@ (%@): %@",
            ParametricEQFormatFrequency(hoverFrequency),
            ParametricEQRegionName(hoverFrequency),
            [self _rangeStringForFrequency:hoverFrequency],
            ParametricEQRegionDescription(hoverFrequency)
        ];

    } else if (soloIndex >= 0 && _findBandIndex < 0) {
        text  = [NSString stringWithFormat:NSLocalizedString(@"Listening to point %ld only. Click Listen again to hear everything.", nil), (long)(soloIndex + 1)];
        color = [NSColor systemOrangeColor];

    } else if ([self _largestBoost] > 6) {
        text  = NSLocalizedString(@"Big boosts can make the sound distort. Lowering the other ranges instead is usually safer.", nil);
        color = [NSColor systemOrangeColor];

    } else {
        text = NSLocalizedString(@"Tip: point at a range to see what it sounds like. Lowering what's too loud usually sounds better than boosting.", nil);
    }

    [_statusLabel setStringValue:text ?: @""];
    [_statusLabel setTextColor:color];
}


- (double) _largestBoost
{
    double result = 0;

    for (NSInteger i = 0; i < [_unit maximumNumberOfBands]; i++) {
        ParametricEQBand band = [_unit bandAtIndex:i];
        if (band.mode != ParametricEQBandModeOn) continue;
        if (band.type == HugEQBandTypeLowCut || band.type == HugEQBandTypeHighCut) continue;

        result = MAX(result, band.gain);
    }

    return result;
}


- (void) _flash:(NSString *)message
{
    _flashMessage = message;

    [_flashTimer invalidate];
    _flashTimer = [NSTimer scheduledTimerWithTimeInterval:8 target:self selector:@selector(_clearFlash:) userInfo:nil repeats:NO];

    [self _updateStatus];
}


- (void) _clearFlash:(NSTimer *)timer
{
    _flashMessage = nil;
    _flashTimer = nil;
    [self _updateStatus];
}


#pragma mark - Undo

- (void) _registerUndo
{
    NSArray *snapshot = [_unit bandDictionaries];
    if (!snapshot || !_undoManager) return;

    [_undoManager registerUndoWithTarget:self handler:^(ParametricEQEditorView *target) {
        [target _restoreBands:snapshot];
    }];

    [_undoManager setActionName:NSLocalizedString(@"Equalizer Change", nil)];
}


- (void) _restoreBands:(NSArray *)bands
{
    // Registers the redo
    [self _registerUndo];

    if (_findBandIndex >= 0) [self _endFinding];

    [_unit setBandDictionaries:bands];
    [_graphView reloadData];
    [self _updateAll];
}


#pragma mark - ParametricEQViewDelegate

- (void) parametricEQViewWillEdit:(ParametricEQView *)view
{
    [self _registerUndo];
}


- (void) parametricEQViewDidEdit:(ParametricEQView *)view
{
    [self _updateAll];
}


- (void) parametricEQViewSelectionDidChange:(ParametricEQView *)view
{
    // Finding is about one point; picking another one ends it
    if (_findBandIndex >= 0 && [view selectedBandIndex] != _findBandIndex) {
        [self _endFinding];
    }

    [self _updateAll];
}


- (void) parametricEQViewHoverDidChange:(ParametricEQView *)view
{
    [self _updateInspector];
    [self _updateStatus];
}


#pragma mark - Inspector Actions

- (BOOL) _getSelectedBand:(ParametricEQBand *)outBand index:(NSInteger *)outIndex
{
    NSInteger index = [_graphView selectedBandIndex];
    if (index < 0 || !_unit) return NO;

    *outBand  = [_unit bandAtIndex:index];
    *outIndex = index;

    return YES;
}


- (void) _setSelectedBand:(ParametricEQBand)band index:(NSInteger)index
{
    [_unit setBand:band atIndex:index];
    [_graphView reloadData];
    [self _updateAll];
}


- (void) _changeType:(id)sender
{
    ParametricEQBand band; NSInteger index;
    if (![self _getSelectedBand:&band index:&index]) return;

    HugEQBandType type = (HugEQBandType)[[_typePopUp selectedItem] tag];
    if (type == band.type) return;

    [self _registerUndo];

    band.type = type;
    band.q = HugEQBandGetDefaultQ(type);

    [self _setSelectedBand:band index:index];
}


- (void) _changeFrequency:(id)sender
{
    ParametricEQBand band; NSInteger index;
    if (![self _getSelectedBand:&band index:&index]) return;

    double frequency = ParametricEQParseFrequency([_frequencyField stringValue]);

    if (isnan(frequency)) {
        NSBeep();
        [self _updateInspector];
        return;
    }

    frequency = MAX(HugEQMinFrequency, MIN(HugEQMaxFrequency, frequency));
    if (fabs(frequency - band.frequency) < 0.01) {
        [self _updateInspector];
        return;
    }

    [self _registerUndo];
    band.frequency = frequency;
    [self _setSelectedBand:band index:index];
}


- (void) _changeGain:(id)sender
{
    ParametricEQBand band; NSInteger index;
    if (![self _getSelectedBand:&band index:&index]) return;

    double gain = ParametricEQParseGain([_gainField stringValue]);

    if (isnan(gain)) {
        NSBeep();
        [self _updateInspector];
        return;
    }

    gain = MAX(-HugEQMaxGain, MIN(HugEQMaxGain, gain));
    if (fabs(gain - band.gain) < 0.01) {
        [self _updateInspector];
        return;
    }

    [self _registerUndo];
    band.gain = gain;
    [self _setSelectedBand:band index:index];
}


- (void) _changeWidth:(id)sender
{
    ParametricEQBand band; NSInteger index;
    if (![self _getSelectedBand:&band index:&index]) return;

    // One undo step per slider drag
    if (!_sliderEditing) {
        [self _registerUndo];
        _sliderEditing = YES;
    }

    float minQ = HugEQBandGetMinQ(band.type);
    float maxQ = HugEQBandGetMaxQ(band.type);

    band.q = minQ * pow(maxQ / minQ, [_widthSlider doubleValue]);
    [self _setSelectedBand:band index:index];

    if ([[NSApp currentEvent] type] != NSEventTypeLeftMouseDragged) {
        _sliderEditing = NO;
    }
}


- (void) _toggleOn:(id)sender
{
    ParametricEQBand band; NSInteger index;
    if (![self _getSelectedBand:&band index:&index]) return;

    [self _registerUndo];

    band.mode = ([_onCheckbox state] == NSControlStateValueOn) ? ParametricEQBandModeOn : ParametricEQBandModeOff;
    [self _setSelectedBand:band index:index];
}


- (void) _toggleListen:(id)sender
{
    NSInteger index = [_graphView selectedBandIndex];
    if (index < 0) return;

    BOOL listen = ([_listenButton state] == NSControlStateValueOn);
    [_unit setSoloBandIndex:listen ? index : -1];

    [self _updateAll];
}


- (void) _remove:(id)sender
{
    [_graphView removeSelectedBand:sender];
    [self _updateAll];
}


#pragma mark - Starting Points

- (NSArray<NSDictionary *> *) _startingPoints
{
    NSDictionary *(^band)(HugEQBandType, float, float, float) = ^(HugEQBandType type, float frequency, float gain, float q) {
        return @{ @"mode": @(ParametricEQBandModeOn), @"type": @(type), @"frequency": @(frequency), @"gain": @(gain), @"q": @(q) };
    };

    NSDictionary *(^bass)(float, float)   = ^(float frequency, float gain) { return band(HugEQBandTypeLowShelf,  frequency, gain, HugEQCutQ); };
    NSDictionary *(^treble)(float, float) = ^(float frequency, float gain) { return band(HugEQBandTypeHighShelf, frequency, gain, HugEQCutQ); };

    return @[
        @{ @"name":     NSLocalizedString(@"Flat", nil),
           @"subtitle": NSLocalizedString(@"Start over with bass and treble points that change nothing", nil),
           @"bands":    @[ bass(120, 0), treble(8000, 0) ] },

        @{ @"name":     NSLocalizedString(@"Tame Boomy Bass", nil),
           @"subtitle": NSLocalizedString(@"Lowers everything below about 150 Hz by 4 dB", nil),
           @"bands":    @[ bass(150, -4), treble(8000, 0) ] },

        @{ @"name":     NSLocalizedString(@"Soften Harsh Treble", nil),
           @"subtitle": NSLocalizedString(@"Lowers everything above about 6 kHz by 3 dB", nil),
           @"bands":    @[ bass(120, 0), treble(6000, -3) ] },

        @{ @"name":     NSLocalizedString(@"Tame Bass and Treble", nil),
           @"subtitle": NSLocalizedString(@"Both of the above. A common start for loud rooms", nil),
           @"bands":    @[ bass(150, -4), treble(6000, -3) ] },

        @{ @"name":     NSLocalizedString(@"Reduce Muddiness", nil),
           @"subtitle": NSLocalizedString(@"Lowers the low mids around 300 Hz by 3 dB", nil),
           @"bands":    @[ bass(120, 0), treble(8000, 0), band(HugEQBandTypeBell, 300, -3, 1.2) ] },

        @{ @"name":     NSLocalizedString(@"Protect Small Speakers", nil),
           @"subtitle": NSLocalizedString(@"Removes deep bass below 50 Hz that small speakers can't play", nil),
           @"bands":    @[ band(HugEQBandTypeLowCut, 50, 0, HugEQCutQ), bass(120, 0), treble(8000, 0) ] },
    ];
}


- (void) _applyStartingPoint:(NSMenuItem *)sender
{
    NSDictionary *startingPoint = [sender representedObject];
    if (!startingPoint || !_unit) return;

    if (_findBandIndex >= 0) [self _endFinding];

    [self _registerUndo];
    [_undoManager setActionName:startingPoint[@"name"]];

    [_unit setSoloBandIndex:-1];
    [_unit setBandDictionaries:startingPoint[@"bands"]];

    [_graphView setSelectedBandIndex:-1];
    [_graphView reloadData];

    [self _flash:[NSString stringWithFormat:NSLocalizedString(@"Applied “%@”. Drag the points to adjust it, or press ⌘Z to undo.", nil), startingPoint[@"name"]]];
    [self _updateAll];
}


#pragma mark - Finding

- (void) _startFinding:(id)sender
{
    if (_findBandIndex >= 0 || !_unit) return;

    double frequency = isnan(_suggestedFrequency) ? 2500 : _suggestedFrequency;

    NSArray *bandsBefore = [_unit bandDictionaries];

    [self _registerUndo];
    NSInteger index = [_graphView addBand:ParametricEQBandMake(HugEQBandTypeBell, frequency, 0, sFindQ)];

    if (index < 0) {
        [self _flash:NSLocalizedString(@"All 12 points are in use. Remove one to find a sound.", nil)];
        return;
    }

    _findBandIndex   = index;
    _bandsBeforeFind = bandsBefore;

    [_unit setSoloBandIndex:index];

    [_bannerLabel setStringValue:[NSString stringWithFormat:NSLocalizedString(@"Playing only a narrow slice of the music. Drag point %ld sideways until the harsh sound is loudest, then click Cut It.", nil), (long)(index + 1)]];

    [_banner setHidden:NO];
    [_findButton setEnabled:NO];
    [self _updateSuggestionButton];
    [self setNeedsLayout:YES];
    [self _updateAll];
}


- (void) _endFinding
{
    if (_findBandIndex >= 0 && [_unit soloBandIndex] == _findBandIndex) {
        [_unit setSoloBandIndex:-1];
    }

    _findBandIndex = -1;
    _bandsBeforeFind = nil;
    _suggestedFrequency = NAN;

    [_graphView setMarkedFrequency:NAN];
    [_banner setHidden:YES];
    [_findButton setEnabled:YES];

    [self setNeedsLayout:YES];
    [self _updateAll];
}


- (void) _finishFinding:(id)sender
{
    NSInteger index = _findBandIndex;
    if (index < 0) return;

    ParametricEQBand band = [_unit bandAtIndex:index];
    band.gain = sFindCutGain;

    [self _endFinding];

    // Part of the same undo step as adding the point
    [_unit setBand:band atIndex:index];
    [_graphView setSelectedBandIndex:index];
    [_graphView reloadData];

    [self _flash:[NSString stringWithFormat:NSLocalizedString(@"Lowered %@ by 6 dB. Drag the point down to lower it more, or up to lower it less.", nil), ParametricEQFormatFrequency(band.frequency)]];
    [self _updateAll];
}


- (void) _cancelFinding:(id)sender
{
    if (_findBandIndex < 0) return;

    NSArray *bandsBefore = _bandsBeforeFind;
    [self _endFinding];

    if (bandsBefore) [_unit setBandDictionaries:bandsBefore];

    [_graphView setSelectedBandIndex:-1];
    [_graphView reloadData];
    [self _updateAll];
}


- (void) _moveToSuggestion:(id)sender
{
    if (_findBandIndex < 0 || isnan(_suggestedFrequency)) return;

    ParametricEQBand band = [_unit bandAtIndex:_findBandIndex];
    band.frequency = _suggestedFrequency;

    [_unit setBand:band atIndex:_findBandIndex];
    [_graphView reloadData];
    [self _updateAll];
}


// Picks the frequency that sticks out most above its surroundings in the
// last few seconds of music, between 150 Hz and 12 kHz
- (void) _updateSuggestionWithAverageLevels:(const float *)levels
{
    double suggestion = NAN;

    if (levels) {
        NSInteger count = [ParametricEQView spectrumBandCount];
        NSInteger reach = 3;    // Half an octave each side
        float bestProminence = 4;  // dB

        for (NSInteger i = reach; i < count - reach; i++) {
            double frequency = [ParametricEQView spectrumFrequencyAtIndex:i];
            if (frequency < 150 || frequency > 12000) continue;
            if (!isfinite(levels[i])) continue;

            double neighborPower = 0;
            for (NSInteger j = i - reach; j <= i + reach; j++) {
                if (j != i && isfinite(levels[j])) neighborPower += pow(10, levels[j] / 10);
            }

            float neighbors = neighborPower > 0 ? 10 * log10(neighborPower / (reach * 2)) : -INFINITY;
            float prominence = levels[i] - neighbors;

            if (prominence > bestProminence) {
                bestProminence = prominence;
                suggestion = frequency;
            }
        }
    }

    // Avoid flicker between neighbors: only move for a clear change
    if (!isnan(suggestion) && !isnan(_suggestedFrequency) && fabs(log2(suggestion / _suggestedFrequency)) < 0.2) {
        return;
    }

    if (isnan(suggestion) && isnan(_suggestedFrequency)) return;

    _suggestedFrequency = suggestion;

    [_graphView setMarkedFrequency:suggestion];
    [_graphView setMarkedFrequencyLabel:isnan(suggestion) ? nil :
        [NSString stringWithFormat:NSLocalizedString(@"Sticks out: %@", nil), ParametricEQFormatFrequency(suggestion)]];

    [self _updateSuggestionButton];
}


- (void) _updateSuggestionButton
{
    BOOL hasSuggestion = !isnan(_suggestedFrequency);

    [_bannerSuggestionButton setHidden:!hasSuggestion];
    [self setNeedsLayout:YES];

    if (hasSuggestion) {
        [_bannerSuggestionButton setTitle:[NSString stringWithFormat:NSLocalizedString(@"Try %@", nil), ParametricEQFormatFrequency(_suggestedFrequency)]];
        [_bannerSuggestionButton setToolTip:NSLocalizedString(@"This frequency has stood out in the music over the last few seconds.", nil)];
    }
}


#pragma mark - Compare

- (void) _setComparing:(BOOL)comparing
{
    if (_comparing == comparing) return;
    _comparing = comparing;

    if (_compareHandler) _compareHandler(comparing);
    [self _updateStatus];
}


@end

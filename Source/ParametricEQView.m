// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import "ParametricEQView.h"

static const double sMinFrequency = 20;
static const double sMaxFrequency = 20000;
static const double sMaxGain      = 18;      // Graph spans +/- this

// Spectrum levels from sSpectrumTop at the top of the graph down to
// sSpectrumTop - sSpectrumRange at the bottom. This puts typical music in
// the lower half, so it doesn't read as EQ gain.
static const double sSpectrumTop   = 18;
static const double sSpectrumRange = 78;

// Tilt applied to the spectrum, in dB per octave around 1 kHz, so typical
// music reads roughly flat
static const double sSpectrumTilt = 2;

static const NSInteger sSpectrumBandsPerOctave = 6;

static const CGFloat sLeftMargin   = 36;
static const CGFloat sRightMargin  = 12;
static const CGFloat sTopMargin    = 24;
static const CGFloat sBottomMargin = 20;

static const CGFloat sPointRadius      = 8;
static const CGFloat sPointHitRadius   = 12;


static NSArray *sGetRegions(void)
{
    static NSArray *sRegions = nil;
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        sRegions = @[
            @[ @20,   @60,    NSLocalizedString(@"Sub-bass", nil),
               NSLocalizedString(@"Felt more than heard. Too much: rumble that wastes speaker power.", nil) ],
            @[ @60,   @250,   NSLocalizedString(@"Bass", nil),
               NSLocalizedString(@"Warmth and punch. Too much: boomy and overpowering.", nil) ],
            @[ @250,  @500,   NSLocalizedString(@"Low mids", nil),
               NSLocalizedString(@"Body. Too much: muddy or boxy.", nil) ],
            @[ @500,  @2000,  NSLocalizedString(@"Mids", nil),
               NSLocalizedString(@"Vocals and most instruments. Too much: honky or nasal.", nil) ],
            @[ @2000, @6000,  NSLocalizedString(@"Presence", nil),
               NSLocalizedString(@"Clarity and bite. Ears are most sensitive here. Too much: harsh, piercing, tiring.", nil) ],
            @[ @6000, @20000, NSLocalizedString(@"Treble", nil),
               NSLocalizedString(@"Sparkle and air. Too much: hissy, sharp “s” sounds.", nil) ],
        ];
    });

    return sRegions;
}


static NSArray *sGetRegionForFrequency(double frequency)
{
    for (NSArray *region in sGetRegions()) {
        if (frequency < [region[1] doubleValue]) return region;
    }

    return [sGetRegions() lastObject];
}


#pragma mark - Text

NSString *ParametricEQFormatFrequency(double frequency)
{
    if (frequency < 1000) {
        return [NSString stringWithFormat:NSLocalizedString(@"%.0f Hz", nil), round(frequency)];
    }

    double k = frequency / 1000;
    NSString *number = [NSString stringWithFormat:@"%.1f", k];
    if ([number hasSuffix:@".0"]) number = [number substringToIndex:[number length] - 2];

    return [NSString stringWithFormat:NSLocalizedString(@"%@ kHz", nil), number];
}


NSString *ParametricEQFormatGain(double gain)
{
    if (fabs(gain) < 0.05) return NSLocalizedString(@"0 dB", nil);

    NSString *number = [NSString stringWithFormat:@"%.1f", fabs(gain)];
    NSString *sign = gain < 0 ? @"−" : @"+";

    return [NSString stringWithFormat:NSLocalizedString(@"%@%@ dB", nil), sign, number];
}


static NSString *sNormalizeNumberString(NSString *string)
{
    string = [[string lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    string = [string stringByReplacingOccurrencesOfString:@"−" withString:@"-"];
    string = [string stringByReplacingOccurrencesOfString:@"," withString:@"."];
    string = [string stringByReplacingOccurrencesOfString:@" " withString:@""];
    return string;
}


static double sScanDouble(NSString *string, NSString **outRemainder)
{
    NSScanner *scanner = [NSScanner scannerWithString:string];
    [scanner setLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];

    double value = 0;
    if (![scanner scanDouble:&value]) return NAN;

    if (outRemainder) *outRemainder = [string substringFromIndex:[scanner scanLocation]];
    return value;
}


double ParametricEQParseFrequency(NSString *string)
{
    NSString *remainder = nil;
    double value = sScanDouble(sNormalizeNumberString(string), &remainder);
    if (isnan(value)) return NAN;

    if ([remainder hasPrefix:@"k"]) {
        value *= 1000;
        remainder = [remainder substringFromIndex:1];
    }

    if ([remainder length] && ![remainder isEqualToString:@"hz"]) return NAN;
    return value > 0 ? value : NAN;
}


double ParametricEQParseGain(NSString *string)
{
    NSString *normalized = sNormalizeNumberString(string);
    if ([normalized hasPrefix:@"+"]) normalized = [normalized substringFromIndex:1];

    NSString *remainder = nil;
    double value = sScanDouble(normalized, &remainder);
    if (isnan(value)) return NAN;

    if ([remainder length] && ![remainder isEqualToString:@"db"]) return NAN;
    return value;
}


NSString *ParametricEQTypeName(HugEQBandType type)
{
    switch (type) {
    case HugEQBandTypeLowShelf:  return NSLocalizedString(@"Bass Shelf", nil);
    case HugEQBandTypeHighShelf: return NSLocalizedString(@"Treble Shelf", nil);
    case HugEQBandTypeLowCut:    return NSLocalizedString(@"Low Cut", nil);
    case HugEQBandTypeHighCut:   return NSLocalizedString(@"High Cut", nil);
    default:                     return NSLocalizedString(@"Bell", nil);
    }
}


NSString *ParametricEQTypeDescription(HugEQBandType type)
{
    switch (type) {
    case HugEQBandTypeLowShelf:  return NSLocalizedString(@"Raises or lowers everything below its frequency, like a bass knob.", nil);
    case HugEQBandTypeHighShelf: return NSLocalizedString(@"Raises or lowers everything above its frequency, like a treble knob.", nil);
    case HugEQBandTypeLowCut:    return NSLocalizedString(@"Removes rumble and deep bass below its frequency.", nil);
    case HugEQBandTypeHighCut:   return NSLocalizedString(@"Removes hiss and sharp highs above its frequency.", nil);
    default:                     return NSLocalizedString(@"Raises or lowers a range around one frequency.", nil);
    }
}


double ParametricEQOctavesForQ(double q)
{
    return (2 / M_LN2) * asinh(1 / (2 * q));
}


NSString *ParametricEQRegionName(double frequency)
{
    return sGetRegionForFrequency(frequency)[2];
}


NSString *ParametricEQRegionDescription(double frequency)
{
    return sGetRegionForFrequency(frequency)[3];
}


#pragma mark - View

@implementation ParametricEQView {
    NSTrackingArea *_trackingArea;

    float *_spectrumInput;
    float *_spectrumOutput;
    BOOL   _hasSpectrum;

    // Combined response, one value per curve sample, cached until bands or size change
    double  *_curve;
    NSInteger _curveCount;
    CGFloat  _curveWidth;

    // Drag state
    NSInteger _dragBandIndex;
    ParametricEQBand _dragStartBand;
    CGPoint  _dragStartLocation;
    BOOL     _didEditDuringDrag;
    BOOL     _listeningDuringDrag;
    NSInteger _soloBeforeDrag;

    NSTimeInterval _lastScrollTime;
}


+ (NSInteger) spectrumBandCount
{
    // 20 Hz to 20 kHz
    return (NSInteger)(log2(sMaxFrequency / sMinFrequency) * sSpectrumBandsPerOctave) + 1;
}


+ (double) spectrumFrequencyAtIndex:(NSInteger)index
{
    return sMinFrequency * pow(2, (double)index / sSpectrumBandsPerOctave);
}


+ (NSColor *) colorForBandAtIndex:(NSInteger)index
{
    static NSArray *sColors = nil;
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        sColors = @[
            [NSColor systemOrangeColor], [NSColor systemTealColor],   [NSColor systemPinkColor],
            [NSColor systemGreenColor],  [NSColor systemPurpleColor], [NSColor systemYellowColor],
            [NSColor systemBlueColor],   [NSColor systemRedColor],    [NSColor systemMintColor],
            [NSColor systemIndigoColor], [NSColor systemBrownColor],  [NSColor systemCyanColor]
        ];
    });

    return sColors[(NSUInteger)index % [sColors count]];
}


- (instancetype) initWithFrame:(NSRect)frameRect
{
    if ((self = [super initWithFrame:frameRect])) {
        NSInteger count = [[self class] spectrumBandCount];

        _spectrumInput  = calloc(count, sizeof(float));
        _spectrumOutput = calloc(count, sizeof(float));

        _selectedBandIndex = -1;
        _hoverBandIndex    = -1;
        _hoverFrequency    = NAN;
        _markedFrequency   = NAN;
        _dragBandIndex     = -1;

        [self setWantsLayer:YES];
        [self setLayerContentsRedrawPolicy:NSViewLayerContentsRedrawOnSetNeedsDisplay];

        [self setAccessibilityElement:YES];
        [self setAccessibilityRole:NSAccessibilityGroupRole];
        [self setAccessibilityLabel:NSLocalizedString(@"Equalizer curve", nil)];
    }

    return self;
}


- (void) dealloc
{
    free(_spectrumInput);
    free(_spectrumOutput);
    free(_curve);
}


- (BOOL) acceptsFirstResponder { return YES; }
- (BOOL) acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL) isOpaque { return YES; }


#pragma mark - Data

- (void) setUnit:(ParametricEQUnit *)unit
{
    _unit = unit;
    [self reloadData];
}


- (void) reloadData
{
    if (_selectedBandIndex >= 0 && [self _bandAtIndex:_selectedBandIndex].mode == ParametricEQBandModeUnused) {
        _selectedBandIndex = -1;
    }

    _curveCount = 0;
    [self setNeedsDisplay:YES];
}


- (ParametricEQBand) _bandAtIndex:(NSInteger)index
{
    return [_unit bandAtIndex:index];
}


- (BOOL) _isVisibleBand:(NSInteger)index
{
    return [self _bandAtIndex:index].mode != ParametricEQBandModeUnused;
}


- (double) _sampleRate
{
    double sampleRate = [_unit sampleRate];
    return sampleRate > 0 ? sampleRate : 48000;
}


- (void) _setBand:(ParametricEQBand)band atIndex:(NSInteger)index
{
    [_unit setBand:band atIndex:index];

    _curveCount = 0;
    [self setNeedsDisplay:YES];

    [_delegate parametricEQViewDidEdit:self];
}


- (void) _willEdit
{
    [_delegate parametricEQViewWillEdit:self];
}


- (void) setSelectedBandIndex:(NSInteger)selectedBandIndex
{
    if (selectedBandIndex >= 0 && ![self _isVisibleBand:selectedBandIndex]) {
        selectedBandIndex = -1;
    }

    if (_selectedBandIndex != selectedBandIndex) {
        _selectedBandIndex = selectedBandIndex;
        [self setNeedsDisplay:YES];
        [_delegate parametricEQViewSelectionDidChange:self];
    }
}


- (NSInteger) addBand:(ParametricEQBand)band
{
    for (NSInteger i = 0; i < [_unit maximumNumberOfBands]; i++) {
        if (![self _isVisibleBand:i]) {
            band.mode = ParametricEQBandModeOn;
            [self _setBand:band atIndex:i];
            [self setSelectedBandIndex:i];
            return i;
        }
    }

    NSBeep();
    return -1;
}


- (void) setSpectrumInputLevels:(const float *)inputLevels outputLevels:(const float *)outputLevels
{
    NSInteger count = [[self class] spectrumBandCount];
    BOOL hasSpectrum = inputLevels && outputLevels;

    if (!hasSpectrum && !_hasSpectrum) return;

    _hasSpectrum = hasSpectrum;

    if (hasSpectrum) {
        memcpy(_spectrumInput,  inputLevels,  count * sizeof(float));
        memcpy(_spectrumOutput, outputLevels, count * sizeof(float));
    }

    [self setNeedsDisplay:YES];
}


- (void) setMarkedFrequency:(double)markedFrequency
{
    if (_markedFrequency != markedFrequency && !(isnan(_markedFrequency) && isnan(markedFrequency))) {
        _markedFrequency = markedFrequency;
        [self setNeedsDisplay:YES];
    }
}


#pragma mark - Geometry

- (CGRect) _plotRect
{
    CGRect bounds = [self bounds];

    return CGRectMake(
        sLeftMargin,
        sBottomMargin,
        MAX(bounds.size.width  - sLeftMargin - sRightMargin, 1),
        MAX(bounds.size.height - sTopMargin  - sBottomMargin, 1)
    );
}


- (CGFloat) _xForFrequency:(double)frequency
{
    CGRect plot = [self _plotRect];
    double fraction = log(frequency / sMinFrequency) / log(sMaxFrequency / sMinFrequency);
    return plot.origin.x + fraction * plot.size.width;
}


- (double) _frequencyForX:(CGFloat)x
{
    CGRect plot = [self _plotRect];
    double fraction = (x - plot.origin.x) / plot.size.width;
    return sMinFrequency * pow(sMaxFrequency / sMinFrequency, fraction);
}


- (CGFloat) _yForGain:(double)gain
{
    CGRect plot = [self _plotRect];
    return CGRectGetMidY(plot) + (gain / sMaxGain) * (plot.size.height / 2);
}


- (double) _gainForY:(CGFloat)y
{
    CGRect plot = [self _plotRect];
    return ((y - CGRectGetMidY(plot)) / (plot.size.height / 2)) * sMaxGain;
}


- (CGFloat) _yForSpectrumLevel:(double)level frequency:(double)frequency
{
    CGRect plot = [self _plotRect];

    level += sSpectrumTilt * log2(frequency / 1000);

    double fraction = (level - (sSpectrumTop - sSpectrumRange)) / sSpectrumRange;
    fraction = MAX(0, MIN(1, fraction));

    return plot.origin.y + fraction * plot.size.height;
}


- (CGPoint) _pointForBand:(ParametricEQBand)band
{
    BOOL isCut = (band.type == HugEQBandTypeLowCut || band.type == HugEQBandTypeHighCut);

    return CGPointMake(
        [self _xForFrequency:band.frequency],
        [self _yForGain:isCut ? 0 : band.gain]
    );
}


- (NSInteger) _bandIndexAtPoint:(CGPoint)point
{
    NSInteger result = -1;
    CGFloat bestDistance = sPointHitRadius;

    // The selected band draws on top, so it wins ties
    for (NSInteger i = 0; i < [_unit maximumNumberOfBands]; i++) {
        ParametricEQBand band = [self _bandAtIndex:i];
        if (band.mode == ParametricEQBandModeUnused) continue;

        CGPoint center = [self _pointForBand:band];
        CGFloat distance = hypot(center.x - point.x, center.y - point.y);

        if (distance < bestDistance || (distance <= bestDistance && i == _selectedBandIndex)) {
            bestDistance = distance;
            result = i;
        }
    }

    return result;
}


#pragma mark - Curve

- (void) _updateCurveIfNeeded
{
    CGRect plot = [self _plotRect];
    NSInteger count = (NSInteger)ceil(plot.size.width / 2) + 1;

    if (_curveCount == count && _curveWidth == plot.size.width) return;

    free(_curve);
    _curve = calloc(count, sizeof(double));
    _curveCount = count;
    _curveWidth = plot.size.width;

    double sampleRate = [self _sampleRate];

    for (NSInteger b = 0; b < [_unit maximumNumberOfBands]; b++) {
        HugEQBand band = ParametricEQBandGetFilterBand([self _bandAtIndex:b]);
        if (!band.enabled) continue;

        for (NSInteger i = 0; i < count; i++) {
            double frequency = [self _frequencyForX:plot.origin.x + (plot.size.width * i) / (count - 1)];
            _curve[i] += HugEQBandGetResponse(band, sampleRate, frequency);
        }
    }
}


- (NSBezierPath *) _pathForResponse:(double (^)(double frequency))response closeToZero:(BOOL)closeToZero
{
    CGRect plot = [self _plotRect];
    NSInteger count = (NSInteger)ceil(plot.size.width / 2) + 1;

    NSBezierPath *path = [NSBezierPath bezierPath];
    CGFloat minY = plot.origin.y - 2, maxY = CGRectGetMaxY(plot) + 2;

    for (NSInteger i = 0; i < count; i++) {
        CGFloat x = plot.origin.x + (plot.size.width * i) / (count - 1);
        CGFloat y = [self _yForGain:response([self _frequencyForX:x])];
        y = MAX(minY, MIN(maxY, y));

        if (i == 0) {
            if (closeToZero) {
                [path moveToPoint:CGPointMake(x, [self _yForGain:0])];
                [path lineToPoint:CGPointMake(x, y)];
            } else {
                [path moveToPoint:CGPointMake(x, y)];
            }
        } else {
            [path lineToPoint:CGPointMake(x, y)];
        }
    }

    if (closeToZero) {
        [path lineToPoint:CGPointMake(CGRectGetMaxX(plot), [self _yForGain:0])];
        [path closePath];
    }

    return path;
}


#pragma mark - Drawing

- (void) _drawText:(NSString *)text at:(CGPoint)point alignment:(NSTextAlignment)alignment attributes:(NSDictionary *)attributes
{
    CGSize size = [text sizeWithAttributes:attributes];

    if (alignment == NSTextAlignmentCenter) {
        point.x -= size.width / 2;
    } else if (alignment == NSTextAlignmentRight) {
        point.x -= size.width;
    }

    point.y -= size.height / 2;
    [text drawAtPoint:point withAttributes:attributes];
}


- (void) drawRect:(NSRect)dirtyRect
{
    CGRect bounds = [self bounds];
    CGRect plot   = [self _plotRect];

    NSColor *labelColor     = [NSColor labelColor];
    NSColor *secondaryColor = [NSColor secondaryLabelColor];
    NSColor *accentColor    = [NSColor controlAccentColor];

    [[NSColor controlBackgroundColor] set];
    NSRectFill(bounds);

    NSDictionary *smallAttributes = @{
        NSFontAttributeName: [NSFont systemFontOfSize:10],
        NSForegroundColorAttributeName: secondaryColor
    };

    // Regions: names along the top, the hovered one highlighted
    {
        NSArray *hoverRegion = isnan(_hoverFrequency) ? nil : sGetRegionForFrequency(_hoverFrequency);

        for (NSArray *region in sGetRegions()) {
            CGFloat minX = [self _xForFrequency:[region[0] doubleValue]];
            CGFloat maxX = [self _xForFrequency:[region[1] doubleValue]];
            CGRect regionRect = CGRectMake(minX, plot.origin.y, maxX - minX, plot.size.height);

            BOOL isHovered = (region == hoverRegion) && _hoverBandIndex < 0 && !_dragging;

            if (isHovered) {
                [[labelColor colorWithAlphaComponent:0.05] set];
                NSRectFillUsingOperation(regionRect, NSCompositingOperationSourceOver);
            }

            if (minX > plot.origin.x + 1) {
                NSBezierPath *divider = [NSBezierPath bezierPath];
                CGFloat x = round(minX) + 0.5;
                [divider moveToPoint:CGPointMake(x, CGRectGetMaxY(plot))];
                [divider lineToPoint:CGPointMake(x, CGRectGetMaxY(plot) + sTopMargin)];
                [[labelColor colorWithAlphaComponent:0.12] set];
                [divider stroke];
            }

            NSDictionary *attributes = @{
                NSFontAttributeName: isHovered ? [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold] : [NSFont systemFontOfSize:10],
                NSForegroundColorAttributeName: isHovered ? labelColor : secondaryColor
            };

            [self _drawText:region[2] at:CGPointMake(CGRectGetMidX(regionRect), CGRectGetMaxY(plot) + sTopMargin / 2) alignment:NSTextAlignmentCenter attributes:attributes];

        }
    }

    // Grid
    {
        NSBezierPath *minorGrid = [NSBezierPath bezierPath];
        NSBezierPath *majorGrid = [NSBezierPath bezierPath];

        double minorFrequencies[] = { 30, 40, 60, 70, 80, 90, 300, 400, 600, 700, 800, 900, 3000, 4000, 6000, 7000, 8000, 9000 };
        double majorFrequencies[] = { 50, 100, 200, 500, 1000, 2000, 5000, 10000 };

        for (NSInteger i = 0; i < sizeof(minorFrequencies) / sizeof(double); i++) {
            CGFloat x = round([self _xForFrequency:minorFrequencies[i]]) + 0.5;
            [minorGrid moveToPoint:CGPointMake(x, plot.origin.y)];
            [minorGrid lineToPoint:CGPointMake(x, CGRectGetMaxY(plot))];
        }

        for (NSInteger i = 0; i < sizeof(majorFrequencies) / sizeof(double); i++) {
            CGFloat x = round([self _xForFrequency:majorFrequencies[i]]) + 0.5;
            [majorGrid moveToPoint:CGPointMake(x, plot.origin.y)];
            [majorGrid lineToPoint:CGPointMake(x, CGRectGetMaxY(plot))];

            NSString *label = majorFrequencies[i] >= 1000 ?
                [NSString stringWithFormat:@"%gk", majorFrequencies[i] / 1000] :
                [NSString stringWithFormat:@"%g", majorFrequencies[i]];

            [self _drawText:label at:CGPointMake(x, sBottomMargin / 2) alignment:NSTextAlignmentCenter attributes:smallAttributes];
        }

        [self _drawText:@"Hz" at:CGPointMake(plot.origin.x + 2, sBottomMargin / 2) alignment:NSTextAlignmentLeft attributes:smallAttributes];

        for (NSInteger gain = -12; gain <= 12; gain += 6) {
            CGFloat y = round([self _yForGain:gain]) + 0.5;

            if (gain != 0) {
                [majorGrid moveToPoint:CGPointMake(plot.origin.x, y)];
                [majorGrid lineToPoint:CGPointMake(CGRectGetMaxX(plot), y)];
            }

            NSString *label = gain == 0 ? @"0 dB" : [NSString stringWithFormat:@"%@%ld", gain > 0 ? @"+" : @"−", (long)labs(gain)];
            [self _drawText:label at:CGPointMake(plot.origin.x - 5, y) alignment:NSTextAlignmentRight attributes:smallAttributes];
        }

        [minorGrid setLineWidth:1];
        [[labelColor colorWithAlphaComponent:0.04] set];
        [minorGrid stroke];

        [majorGrid setLineWidth:1];
        [[labelColor colorWithAlphaComponent:0.08] set];
        [majorGrid stroke];

        NSBezierPath *zeroLine = [NSBezierPath bezierPath];
        CGFloat zeroY = round([self _yForGain:0]) + 0.5;
        [zeroLine moveToPoint:CGPointMake(plot.origin.x, zeroY)];
        [zeroLine lineToPoint:CGPointMake(CGRectGetMaxX(plot), zeroY)];
        [[labelColor colorWithAlphaComponent:0.22] set];
        [zeroLine stroke];

        [[labelColor colorWithAlphaComponent:0.12] set];
        NSFrameRectWithWidthUsingOperation(plot, 1, NSCompositingOperationSourceOver);
    }

    [NSGraphicsContext saveGraphicsState];
    NSRectClip(plot);

    // Spectrum: input as a filled area, output as a line
    if (_hasSpectrum) {
        NSInteger count = [[self class] spectrumBandCount];

        NSBezierPath *input  = [NSBezierPath bezierPath];
        NSBezierPath *output = [NSBezierPath bezierPath];

        [input moveToPoint:CGPointMake(plot.origin.x, plot.origin.y)];

        for (NSInteger i = 0; i < count; i++) {
            double frequency = [[self class] spectrumFrequencyAtIndex:i];
            CGFloat x = [self _xForFrequency:frequency];

            CGPoint inputPoint  = CGPointMake(x, [self _yForSpectrumLevel:_spectrumInput[i]  frequency:frequency]);
            CGPoint outputPoint = CGPointMake(x, [self _yForSpectrumLevel:_spectrumOutput[i] frequency:frequency]);

            [input lineToPoint:inputPoint];

            if (i == 0) {
                [output moveToPoint:outputPoint];
            } else {
                [output lineToPoint:outputPoint];
            }
        }

        [input lineToPoint:CGPointMake(CGRectGetMaxX(plot), plot.origin.y)];
        [input closePath];

        [[labelColor colorWithAlphaComponent:0.10] set];
        [input fill];

        [output setLineWidth:1.25];
        [output setLineJoinStyle:NSLineJoinStyleRound];
        [[labelColor colorWithAlphaComponent:0.55] set];
        [output stroke];
    }

    // Hairline under the pointer
    if (!isnan(_hoverFrequency) && _hoverBandIndex < 0 && !_dragging) {
        CGFloat x = round([self _xForFrequency:_hoverFrequency]) + 0.5;

        NSBezierPath *hairline = [NSBezierPath bezierPath];
        [hairline moveToPoint:CGPointMake(x, plot.origin.y)];
        [hairline lineToPoint:CGPointMake(x, CGRectGetMaxY(plot))];
        [[labelColor colorWithAlphaComponent:0.25] set];
        [hairline stroke];
    }

    [self _updateCurveIfNeeded];
    double sampleRate = [self _sampleRate];

    // The selected band on its own
    if (_selectedBandIndex >= 0) {
        HugEQBand band = ParametricEQBandGetFilterBand([self _bandAtIndex:_selectedBandIndex]);
        band.enabled = YES;

        NSBezierPath *path = [self _pathForResponse:^(double frequency) {
            return HugEQBandGetResponse(band, sampleRate, frequency);
        } closeToZero:YES];

        NSColor *color = [[self class] colorForBandAtIndex:_selectedBandIndex];
        [[color colorWithAlphaComponent:0.22] set];
        [path fill];
    }

    // Combined curve
    {
        double *curve = _curve;
        NSInteger curveCount = _curveCount;

        double (^response)(double) = ^(double frequency) {
            double fraction = log(frequency / sMinFrequency) / log(sMaxFrequency / sMinFrequency);
            NSInteger index = (NSInteger)llround(fraction * (curveCount - 1));
            index = MAX(0, MIN(curveCount - 1, index));
            return curve[index];
        };

        NSBezierPath *fill = [self _pathForResponse:response closeToZero:YES];
        [[accentColor colorWithAlphaComponent:0.12] set];
        [fill fill];

        NSBezierPath *line = [self _pathForResponse:response closeToZero:NO];
        [line setLineWidth:2.5];
        [line setLineJoinStyle:NSLineJoinStyleRound];
        [line setLineCapStyle:NSLineCapStyleRound];
        [accentColor set];
        [line stroke];
    }

    [NSGraphicsContext restoreGraphicsState];

    // Marked frequency: a small arrow above the graph
    if (!isnan(_markedFrequency)) {
        CGFloat x = [self _xForFrequency:_markedFrequency];
        CGFloat top = CGRectGetMaxY(plot);

        NSBezierPath *arrow = [NSBezierPath bezierPath];
        [arrow moveToPoint:CGPointMake(x, top - 1)];
        [arrow lineToPoint:CGPointMake(x - 6, top + 9)];
        [arrow lineToPoint:CGPointMake(x + 6, top + 9)];
        [arrow closePath];

        [[NSColor systemRedColor] set];
        [arrow fill];

        if (_markedFrequencyLabel) {
            NSDictionary *attributes = @{
                NSFontAttributeName: [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold],
                NSForegroundColorAttributeName: [NSColor systemRedColor]
            };

            CGSize size = [_markedFrequencyLabel sizeWithAttributes:attributes];
            CGFloat labelX = x + 9;
            if (labelX + size.width > CGRectGetMaxX(plot)) labelX = x - 9 - size.width;

            [_markedFrequencyLabel drawAtPoint:CGPointMake(labelX, top - size.height - 2) withAttributes:attributes];
        }
    }

    // Points, selected on top
    for (NSInteger pass = 0; pass < 2; pass++) {
        for (NSInteger i = 0; i < [_unit maximumNumberOfBands]; i++) {
            BOOL isSelected = (i == _selectedBandIndex);
            if ((pass == 1) != isSelected) continue;

            ParametricEQBand band = [self _bandAtIndex:i];
            if (band.mode == ParametricEQBandModeUnused) continue;

            [self _drawPointForBand:band index:i selected:isSelected];
        }
    }

    // Value bubble for the hovered or dragged point
    NSInteger bubbleIndex = _dragging ? _dragBandIndex : _hoverBandIndex;
    if (bubbleIndex >= 0 && [self _isVisibleBand:bubbleIndex]) {
        [self _drawBubbleForBandAtIndex:bubbleIndex];
    }

    // Legend, or a hint while nothing plays
    {
        NSDictionary *attributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:10],
            NSForegroundColorAttributeName: secondaryColor
        };

        if (_hasSpectrum) {
            CGFloat y = CGRectGetMaxY(plot) - 12;
            CGFloat x = plot.origin.x + 10;

            [[labelColor colorWithAlphaComponent:0.10] set];
            NSRectFillUsingOperation(CGRectMake(x, y - 4, 12, 8), NSCompositingOperationSourceOver);
            x += 16;

            NSString *beforeText = NSLocalizedString(@"Music before EQ", nil);
            CGSize beforeSize = [beforeText sizeWithAttributes:attributes];
            [beforeText drawAtPoint:CGPointMake(x, y - beforeSize.height / 2) withAttributes:attributes];
            x += beforeSize.width + 14;

            NSBezierPath *line = [NSBezierPath bezierPath];
            [line moveToPoint:CGPointMake(x, y)];
            [line lineToPoint:CGPointMake(x + 14, y)];
            [line setLineWidth:1.25];
            [[labelColor colorWithAlphaComponent:0.55] set];
            [line stroke];
            x += 18;

            NSString *afterText = NSLocalizedString(@"After EQ", nil);
            CGSize afterSize = [afterText sizeWithAttributes:attributes];
            [afterText drawAtPoint:CGPointMake(x, y - afterSize.height / 2) withAttributes:attributes];

        } else {
            NSString *hint = NSLocalizedString(@"Play a song to see its sound here", nil);
            [self _drawText:hint at:CGPointMake(CGRectGetMidX(plot), plot.origin.y + 14) alignment:NSTextAlignmentCenter attributes:attributes];
        }
    }
}


- (void) _drawPointForBand:(ParametricEQBand)band index:(NSInteger)index selected:(BOOL)selected
{
    CGPoint center = [self _pointForBand:band];
    NSColor *color = [[self class] colorForBandAtIndex:index];

    BOOL isOff = (band.mode == ParametricEQBandModeOff);
    BOOL isHot = selected || index == _hoverBandIndex || (_dragging && index == _dragBandIndex);
    CGFloat radius = isHot ? sPointRadius + 1.5 : sPointRadius;

    if (selected) {
        NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:CGRectInset(CGRectMake(center.x, center.y, 0, 0), -(radius + 5), -(radius + 5))];
        [[color colorWithAlphaComponent:0.3] set];
        [ring fill];
    }

    CGRect circleRect = CGRectInset(CGRectMake(center.x, center.y, 0, 0), -radius, -radius);
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:circleRect];

    if (isOff) {
        [[NSColor controlBackgroundColor] set];
        [circle fill];
        [circle setLineWidth:1.5];
        [[color colorWithAlphaComponent:0.6] set];
        [circle stroke];
    } else {
        [color set];
        [circle fill];
        [circle setLineWidth:1.5];
        [[NSColor colorWithWhite:1 alpha:0.9] set];
        [circle stroke];
    }

    NSDictionary *attributes = @{
        NSFontAttributeName: [NSFont systemFontOfSize:(radius > sPointRadius ? 10 : 9) weight:NSFontWeightBold],
        NSForegroundColorAttributeName: isOff ? [color colorWithAlphaComponent:0.8] : [NSColor whiteColor]
    };

    NSString *number = [NSString stringWithFormat:@"%ld", (long)(index + 1)];
    CGSize size = [number sizeWithAttributes:attributes];
    [number drawAtPoint:CGPointMake(center.x - size.width / 2, center.y - size.height / 2) withAttributes:attributes];
}


- (NSString *) _bubbleTextForBand:(ParametricEQBand)band
{
    NSMutableArray *parts = [NSMutableArray array];

    [parts addObject:ParametricEQTypeName(band.type)];
    [parts addObject:ParametricEQFormatFrequency(band.frequency)];

    if (band.type != HugEQBandTypeLowCut && band.type != HugEQBandTypeHighCut) {
        [parts addObject:ParametricEQFormatGain(band.gain)];
    }

    if (band.mode == ParametricEQBandModeOff) {
        [parts addObject:NSLocalizedString(@"Off", nil)];
    }

    return [parts componentsJoinedByString:@"  ·  "];
}


- (void) _drawBubbleForBandAtIndex:(NSInteger)index
{
    ParametricEQBand band = [self _bandAtIndex:index];
    CGPoint center = [self _pointForBand:band];
    CGRect bounds = [self bounds];

    NSDictionary *attributes = @{
        NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [NSColor labelColor]
    };

    NSString *text = [self _bubbleTextForBand:band];
    CGSize textSize = [text sizeWithAttributes:attributes];

    CGRect bubble = CGRectMake(0, 0, ceil(textSize.width) + 14, ceil(textSize.height) + 6);
    bubble.origin.x = center.x - bubble.size.width / 2;
    bubble.origin.y = center.y + sPointRadius + 8;

    if (CGRectGetMaxY(bubble) > CGRectGetMaxY(bounds) - 2) {
        bubble.origin.y = center.y - sPointRadius - 8 - bubble.size.height;
    }

    bubble.origin.x = MAX(2, MIN(CGRectGetMaxX(bounds) - bubble.size.width - 2, bubble.origin.x));

    NSShadow *shadow = [[NSShadow alloc] init];
    [shadow setShadowColor:[NSColor colorWithWhite:0 alpha:0.25]];
    [shadow setShadowOffset:NSMakeSize(0, -1)];
    [shadow setShadowBlurRadius:3];

    [NSGraphicsContext saveGraphicsState];
    [shadow set];
    [[NSColor windowBackgroundColor] set];
    [[NSBezierPath bezierPathWithRoundedRect:bubble xRadius:5 yRadius:5] fill];
    [NSGraphicsContext restoreGraphicsState];

    [[[[self class] colorForBandAtIndex:index] colorWithAlphaComponent:0.8] set];
    NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:CGRectInset(bubble, 0.5, 0.5) xRadius:5 yRadius:5];
    [border setLineWidth:1];
    [border stroke];

    [text drawAtPoint:CGPointMake(bubble.origin.x + 7, bubble.origin.y + 3) withAttributes:attributes];
}


#pragma mark - Hover

- (void) updateTrackingAreas
{
    [super updateTrackingAreas];

    if (_trackingArea) [self removeTrackingArea:_trackingArea];

    _trackingArea = [[NSTrackingArea alloc] initWithRect:CGRectZero
                                                 options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];
}


- (void) _updateHoverWithEvent:(NSEvent *)event
{
    CGPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    CGRect plot = CGRectInset([self _plotRect], -sPointRadius, -sPointRadius);

    NSInteger hoverBandIndex = [self _bandIndexAtPoint:point];
    double hoverFrequency = CGRectContainsPoint(plot, point) ? [self _frequencyForX:point.x] : NAN;

    if (!isnan(hoverFrequency)) {
        hoverFrequency = MAX(sMinFrequency, MIN(sMaxFrequency, hoverFrequency));
    }

    if (hoverBandIndex >= 0) {
        [[NSCursor openHandCursor] set];
    } else {
        [[NSCursor arrowCursor] set];
    }

    BOOL changed = (hoverBandIndex != _hoverBandIndex) ||
        (isnan(hoverFrequency) != isnan(_hoverFrequency)) ||
        (!isnan(hoverFrequency) && fabs(hoverFrequency - _hoverFrequency) > 0.01);

    _hoverBandIndex = hoverBandIndex;
    _hoverFrequency = hoverFrequency;

    if (changed) {
        [self setNeedsDisplay:YES];
        [_delegate parametricEQViewHoverDidChange:self];
    }
}


- (void) mouseMoved:(NSEvent *)event
{
    [self _updateHoverWithEvent:event];
}


- (void) mouseEntered:(NSEvent *)event
{
    [self _updateHoverWithEvent:event];
}


- (void) mouseExited:(NSEvent *)event
{
    if (_dragging) return;

    [[NSCursor arrowCursor] set];

    _hoverBandIndex = -1;
    _hoverFrequency = NAN;

    [self setNeedsDisplay:YES];
    [_delegate parametricEQViewHoverDidChange:self];
}


#pragma mark - Mouse

- (void) mouseDown:(NSEvent *)event
{
    [[self window] makeFirstResponder:self];

    CGPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger index = [self _bandIndexAtPoint:point];

    if (index < 0) {
        if ([event clickCount] == 2 && CGRectContainsPoint([self _plotRect], point)) {
            double gain = [self _gainForY:point.y];
            if (fabs(gain) < 1) gain = 0;

            [self _willEdit];
            [self addBand:ParametricEQBandMake(HugEQBandTypeBell, [self _frequencyForX:point.x], gain, 1.0)];

        } else {
            [self setSelectedBandIndex:-1];
        }

        return;
    }

    [self setSelectedBandIndex:index];

    _dragging          = YES;
    _dragBandIndex     = index;
    _dragStartBand     = [self _bandAtIndex:index];
    _dragStartLocation = point;
    _didEditDuringDrag = NO;
    _soloBeforeDrag    = [_unit soloBandIndex];

    [[NSCursor closedHandCursor] set];
    [self _updateDragListeningWithFlags:[event modifierFlags]];

    [self setNeedsDisplay:YES];
    [_delegate parametricEQViewHoverDidChange:self];
}


- (void) _updateDragListeningWithFlags:(NSEventModifierFlags)flags
{
    BOOL listen = _dragging && (flags & NSEventModifierFlagOption);
    if (listen == _listeningDuringDrag) return;

    _listeningDuringDrag = listen;
    [_unit setSoloBandIndex:listen ? _dragBandIndex : _soloBeforeDrag];

    [_delegate parametricEQViewHoverDidChange:self];
}


- (void) flagsChanged:(NSEvent *)event
{
    [self _updateDragListeningWithFlags:[event modifierFlags]];
    [super flagsChanged:event];
}


- (void) mouseDragged:(NSEvent *)event
{
    if (!_dragging) return;

    CGPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    CGRect plot = [self _plotRect];

    BOOL fine = ([event modifierFlags] & NSEventModifierFlagShift) != 0;
    CGFloat scale = fine ? 0.2 : 1.0;

    CGFloat dx = (point.x - _dragStartLocation.x) * scale;
    CGFloat dy = (point.y - _dragStartLocation.y) * scale;

    ParametricEQBand band = _dragStartBand;

    double octavesPerPoint = log2(sMaxFrequency / sMinFrequency) / plot.size.width;
    band.frequency = _dragStartBand.frequency * pow(2, dx * octavesPerPoint);
    band.frequency = MAX(sMinFrequency, MIN(sMaxFrequency, band.frequency));

    if (band.type != HugEQBandTypeLowCut && band.type != HugEQBandTypeHighCut) {
        double gainPerPoint = (sMaxGain * 2) / plot.size.height;
        band.gain = _dragStartBand.gain + dy * gainPerPoint;
        band.gain = MAX(-HugEQMaxGain, MIN(HugEQMaxGain, band.gain));

        // 0 dB is sticky, so it's easy to go back to "no change"
        if (!fine && fabs(band.gain) < 0.4) band.gain = 0;
    }

    if (!_didEditDuringDrag) {
        [self _willEdit];
        _didEditDuringDrag = YES;
    }

    [self _setBand:band atIndex:_dragBandIndex];
    [_delegate parametricEQViewHoverDidChange:self];
}


- (void) mouseUp:(NSEvent *)event
{
    if (!_dragging) return;

    [self _updateDragListeningWithFlags:0];

    _dragging = NO;
    _dragBandIndex = -1;

    [self _updateHoverWithEvent:event];
    [self setNeedsDisplay:YES];
    [_delegate parametricEQViewHoverDidChange:self];
}


- (void) scrollWheel:(NSEvent *)event
{
    CGPoint point = [self convertPoint:[event locationInWindow] fromView:nil];

    NSInteger index = [self _bandIndexAtPoint:point];
    if (index < 0 && CGRectContainsPoint([self _plotRect], point)) index = _selectedBandIndex;
    if (index < 0) return;

    ParametricEQBand band = [self _bandAtIndex:index];
    if (band.type == HugEQBandTypeLowCut || band.type == HugEQBandTypeHighCut) return;

    double delta = [event scrollingDeltaY];
    if (![event hasPreciseScrollingDeltas]) delta *= 8;
    if (delta == 0) return;

    // One undo step per scroll gesture
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if ([event phase] == NSEventPhaseBegan || ([event phase] == NSEventPhaseNone && [event momentumPhase] == NSEventPhaseNone && (now - _lastScrollTime) > 0.5)) {
        [self _willEdit];
    }
    _lastScrollTime = now;

    // Scrolling up makes the band narrower (higher Q)
    band.q = band.q * exp(delta * 0.01);
    band.q = MAX(HugEQBandGetMinQ(band.type), MIN(HugEQBandGetMaxQ(band.type), band.q));

    [self setSelectedBandIndex:index];
    [self _setBand:band atIndex:index];
    [_delegate parametricEQViewHoverDidChange:self];
}


#pragma mark - Keyboard

- (void) keyDown:(NSEvent *)event
{
    NSString *characters = [event charactersIgnoringModifiers];
    unichar c = [characters length] ? [characters characterAtIndex:0] : 0;

    if (_selectedBandIndex < 0) {
        [super keyDown:event];
        return;
    }

    ParametricEQBand band = [self _bandAtIndex:_selectedBandIndex];
    BOOL large = ([event modifierFlags] & NSEventModifierFlagShift) != 0;
    BOOL isCut = (band.type == HugEQBandTypeLowCut || band.type == HugEQBandTypeHighCut);

    switch (c) {
    case NSDeleteCharacter:
    case NSBackspaceCharacter:
    case NSDeleteFunctionKey:
        [self removeSelectedBand:self];
        return;

    case NSLeftArrowFunctionKey:
    case NSRightArrowFunctionKey: {
        double octaves = (large ? 1.0 / 3 : 1.0 / 24) * (c == NSLeftArrowFunctionKey ? -1 : 1);
        band.frequency = MAX(sMinFrequency, MIN(sMaxFrequency, band.frequency * pow(2, octaves)));
        break;
    }

    case NSUpArrowFunctionKey:
    case NSDownArrowFunctionKey:
        if (isCut) return;
        band.gain += (large ? 3 : 0.5) * (c == NSDownArrowFunctionKey ? -1 : 1);
        band.gain = MAX(-HugEQMaxGain, MIN(HugEQMaxGain, band.gain));
        break;

    case 27: // Escape
        [self setSelectedBandIndex:-1];
        return;

    default:
        [super keyDown:event];
        return;
    }

    [self _willEdit];
    [self _setBand:band atIndex:_selectedBandIndex];
    [_delegate parametricEQViewHoverDidChange:self];
}


- (IBAction) removeSelectedBand:(id)sender
{
    NSInteger index = _selectedBandIndex;
    if (index < 0) return;

    [self _willEdit];

    if ([_unit soloBandIndex] == index) [_unit setSoloBandIndex:-1];

    ParametricEQBand band = [self _bandAtIndex:index];
    band.mode = ParametricEQBandModeUnused;

    [self setSelectedBandIndex:-1];
    [self _setBand:band atIndex:index];

    _hoverBandIndex = -1;
    [_delegate parametricEQViewHoverDidChange:self];
}


#pragma mark - Context Menu

- (NSMenu *) menuForEvent:(NSEvent *)event
{
    CGPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger index = [self _bandIndexAtPoint:point];

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];

    if (index < 0) {
        if (!CGRectContainsPoint([self _plotRect], point)) return nil;

        NSMenuItem *item = [menu addItemWithTitle:NSLocalizedString(@"Add Point Here", nil) action:@selector(_addBandFromMenu:) keyEquivalent:@""];
        [item setTarget:self];
        [item setRepresentedObject:[NSValue valueWithPoint:point]];

        return menu;
    }

    [self setSelectedBandIndex:index];
    ParametricEQBand band = [self _bandAtIndex:index];

    for (NSInteger type = 0; type < HugEQBandTypeCount; type++) {
        NSMenuItem *item = [menu addItemWithTitle:ParametricEQTypeName((HugEQBandType)type) action:@selector(_changeTypeFromMenu:) keyEquivalent:@""];
        [item setTarget:self];
        [item setTag:type];
        [item setToolTip:ParametricEQTypeDescription((HugEQBandType)type)];
        [item setState:(band.type == type) ? NSControlStateValueOn : NSControlStateValueOff];
    }

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *onItem = [menu addItemWithTitle:NSLocalizedString(@"On", nil) action:@selector(_toggleOnFromMenu:) keyEquivalent:@""];
    [onItem setTarget:self];
    [onItem setState:(band.mode == ParametricEQBandModeOn) ? NSControlStateValueOn : NSControlStateValueOff];

    NSMenuItem *listenItem = [menu addItemWithTitle:NSLocalizedString(@"Listen to This Point Only", nil) action:@selector(_toggleListenFromMenu:) keyEquivalent:@""];
    [listenItem setTarget:self];
    [listenItem setState:([_unit soloBandIndex] == index) ? NSControlStateValueOn : NSControlStateValueOff];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *removeItem = [menu addItemWithTitle:NSLocalizedString(@"Remove", nil) action:@selector(removeSelectedBand:) keyEquivalent:@""];
    [removeItem setTarget:self];

    return menu;
}


- (void) _addBandFromMenu:(NSMenuItem *)sender
{
    CGPoint point = [[sender representedObject] pointValue];
    double gain = [self _gainForY:point.y];
    if (fabs(gain) < 1) gain = 0;

    [self _willEdit];
    [self addBand:ParametricEQBandMake(HugEQBandTypeBell, [self _frequencyForX:point.x], gain, 1.0)];
}


- (void) _changeTypeFromMenu:(NSMenuItem *)sender
{
    if (_selectedBandIndex < 0) return;

    ParametricEQBand band = [self _bandAtIndex:_selectedBandIndex];
    HugEQBandType type = (HugEQBandType)[sender tag];
    if (band.type == type) return;

    [self _willEdit];

    band.type = type;
    band.q = HugEQBandGetDefaultQ(type);

    [self _setBand:band atIndex:_selectedBandIndex];
}


- (void) _toggleOnFromMenu:(NSMenuItem *)sender
{
    if (_selectedBandIndex < 0) return;

    [self _willEdit];

    ParametricEQBand band = [self _bandAtIndex:_selectedBandIndex];
    band.mode = (band.mode == ParametricEQBandModeOn) ? ParametricEQBandModeOff : ParametricEQBandModeOn;

    [self _setBand:band atIndex:_selectedBandIndex];
}


- (void) _toggleListenFromMenu:(NSMenuItem *)sender
{
    if (_selectedBandIndex < 0) return;

    BOOL isListening = ([_unit soloBandIndex] == _selectedBandIndex);
    [_unit setSoloBandIndex:isListening ? -1 : _selectedBandIndex];

    [_delegate parametricEQViewDidEdit:self];
}


@end

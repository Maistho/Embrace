// (c) 2014-2024 Ricci Adams
// MIT License (or) 1-clause BSD License

#import "EditGraphicEQEffectController.h"
#import "Effect.h"
#import "EffectAdditions.h"
#import "EffectType.h"
#import "GraphicEQView.h"
#import "HugSpectrumAnalyzer.h"
#import "Player.h"
#import <QuartzCore/QuartzCore.h>

#import <AudioUnit/AUCocoaUIView.h>

@interface EditGraphicEQEffectController ()

@property (nonatomic, weak) IBOutlet NSVisualEffectView *backgroundView;
@property (nonatomic, weak) IBOutlet GraphicEQView *graphicEQView;

@end


// Displayed levels fall at most this fast, in dB per second
static const float sSpectrumReleaseRate = 30;

// With no samples for this long, playback has stopped or the EQ left the chain
static const CFTimeInterval sSpectrumSilenceTimeout = 0.25;


@implementation EditGraphicEQEffectController {
    CADisplayLink *_displayLink;
    CFTimeInterval _lastTickTime;
    CFTimeInterval _lastSamplesTime;

    HugSpectrumAnalyzer *_inputAnalyzer;
    HugSpectrumAnalyzer *_outputAnalyzer;

    // Latest analysis, in dB
    float _measuredInputLevels[31];
    float _measuredOutputLevels[31];

    // After release ballistics, as shown
    float _inputLevels[31];
    float _outputLevels[31];
}


- (void) dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];

    [_displayLink invalidate];
    HugSpectrumAnalyzerFree(_inputAnalyzer);
    HugSpectrumAnalyzerFree(_outputAnalyzer);
}


- (NSString *) windowNibName
{
    return @"EditGraphicEQEffectWindow";
}


- (void) windowDidLoad
{
    [super windowDidLoad];

    [_graphicEQView setAudioUnit:[[self effect] audioUnit]];
   
    CGSize contentSize = CGSizeMake(
        [_graphicEQView numberOfBands] == 10 ? 362 : 765,
        215
    );

    NSWindow *window = [self window];
    [window setContentMinSize:contentSize];
    [window setContentMaxSize:contentSize];
    [window setMovableByWindowBackground:YES];
    [window setTitleVisibility:NSWindowTitleHidden];
    [window setTitlebarAppearsTransparent:YES];

    CGRect rect = [window contentRectForFrameRect:[window frame]];
    rect.size = contentSize;
    rect = [window frameRectForContentRect:rect];

    [window setFrame:rect display:YES animate:NO];
    
    // Adjust subviews (we can't do this in Interface Builder as the NSVisualEffectView
    // obscures the toolbar
    //
    [[self backgroundView] setFrame:[[window contentView] bounds]];

    CGRect eqViewFrame = [[self backgroundView] bounds];
    eqViewFrame.size.height -= 34;
    [[self graphicEQView] setFrame:eqViewFrame];

    [self _resetSpectrum];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(_windowDidBecomeMain:) name:NSWindowDidBecomeMainNotification object:window];
    [nc addObserver:self selector:@selector(_windowVisibilityDidChange:) name:NSWindowDidChangeOcclusionStateNotification object:window];
    [nc addObserver:self selector:@selector(_windowVisibilityDidChange:) name:NSWindowWillCloseNotification object:window];
}


#pragma mark - Spectrum

- (void) _windowDidBecomeMain:(NSNotification *)note
{
    // With several EQ windows open, the frontmost one shows the spectrum
    [[Player sharedInstance] setSpectrumEffect:[self effect]];
    [self _updateSpectrumActive:nil];
}


- (void) _windowVisibilityDidChange:(NSNotification *)note
{
    [self _updateSpectrumActive:note];
}


- (void) _updateSpectrumActive:(NSNotification *)note
{
    NSWindow *window = [self window];
    Player   *player = [Player sharedInstance];

    BOOL isClosing = [[note name] isEqualToString:NSWindowWillCloseNotification];
    BOOL isActive  = !isClosing && [window isVisible] && ([window occlusionState] & NSWindowOcclusionStateVisible);

    if (isActive) {
        if (![player spectrumEffect]) {
            [player setSpectrumEffect:[self effect]];
        }

        if (!_displayLink) {
            _displayLink = [_graphicEQView displayLinkWithTarget:self selector:@selector(_handleDisplayLink:)];
            [_displayLink setPreferredFrameRateRange:CAFrameRateRangeMake(30, 60, 60)];
            [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

            _lastTickTime = 0;
        }

    } else {
        if ([player spectrumEffect] == [self effect]) {
            [player setSpectrumEffect:nil];
        }

        [_displayLink invalidate];
        _displayLink = nil;

        [self _resetSpectrum];
    }
}


- (void) _resetSpectrum
{
    HugSpectrumAnalyzerReset(_inputAnalyzer);
    HugSpectrumAnalyzerReset(_outputAnalyzer);

    for (NSInteger i = 0; i < 31; i++) {
        _measuredInputLevels[i]  = -INFINITY;
        _measuredOutputLevels[i] = -INFINITY;
        _inputLevels[i]  = -INFINITY;
        _outputLevels[i] = -INFINITY;
    }

    [_graphicEQView setSpectrumInputLevels:NULL outputLevels:NULL];
}


- (void) _handleDisplayLink:(CADisplayLink *)displayLink
{
    CFTimeInterval now = [displayLink targetTimestamp];
    CFTimeInterval elapsed = _lastTickTime ? (now - _lastTickTime) : 0;
    _lastTickTime = now;

    Player *player = [Player sharedInstance];
    BOOL isOurs = ([player spectrumEffect] == [self effect]);

    __block BOOL gotSamples = NO;

    if (isOurs) {
        [player readSpectrumSamplesWithBlock:^(BOOL isOutput, const float *samples, NSInteger count, double sampleRate) {
            HugSpectrumAnalyzer **analyzer = isOutput ? &self->_outputAnalyzer : &self->_inputAnalyzer;

            if (!*analyzer || HugSpectrumAnalyzerGetSampleRate(*analyzer) != sampleRate) {
                HugSpectrumAnalyzerFree(*analyzer);
                *analyzer = HugSpectrumAnalyzerCreate(sampleRate);
            }

            HugSpectrumAnalyzerAppend(*analyzer, samples, count);
            gotSamples = YES;
        }];
    }

    NSInteger bandCount = MIN([_graphicEQView numberOfBands], 31);
    if (!bandCount) return;

    if (gotSamples) {
        _lastSamplesTime = now;

        double centers[31];
        for (NSInteger i = 0; i < bandCount; i++) {
            centers[i] = [_graphicEQView centerFrequencyForBandAtIndex:i];
        }

        // Show third-octave bands at the level of an octave band with the same
        // spectral density, so typical music sits at the same height in both EQs
        float bandOffset = 10 * log10f((bandCount == 31) ? 3 : 1);

        HugSpectrumAnalyzerGetBandLevels(_inputAnalyzer,  centers, bandCount, _measuredInputLevels);
        HugSpectrumAnalyzerGetBandLevels(_outputAnalyzer, centers, bandCount, _measuredOutputLevels);

        for (NSInteger i = 0; i < bandCount; i++) {
            if (_inputAnalyzer)  _measuredInputLevels[i]  += bandOffset;
            if (_outputAnalyzer) _measuredOutputLevels[i] += bandOffset;
        }

    } else if ((now - _lastSamplesTime) > sSpectrumSilenceTimeout) {
        // Keep the last analysis between render callbacks, which can be
        // further apart than display frames. Past the timeout, let it fall.
        HugSpectrumAnalyzerReset(_inputAnalyzer);
        HugSpectrumAnalyzerReset(_outputAnalyzer);

        for (NSInteger i = 0; i < 31; i++) {
            _measuredInputLevels[i]  = -INFINITY;
            _measuredOutputLevels[i] = -INFINITY;
        }
    }

    float release = sSpectrumReleaseRate * elapsed;
    BOOL hasLevels = NO;

    for (NSInteger i = 0; i < bandCount; i++) {
        _inputLevels[i]  = MAX(_measuredInputLevels[i],  _inputLevels[i]  - release);
        _outputLevels[i] = MAX(_measuredOutputLevels[i], _outputLevels[i] - release);
    }

    for (NSInteger i = 0; i < bandCount; i++) {
        if (_inputLevels[i] > -GraphicEQViewSpectrumRange || _outputLevels[i] > -GraphicEQViewSpectrumRange) {
            hasLevels = YES;
            break;
        }
    }

    if (hasLevels) {
        [_graphicEQView setSpectrumInputLevels:_inputLevels outputLevels:_outputLevels];
    } else {
        [_graphicEQView setSpectrumInputLevels:NULL outputLevels:NULL];
    }
}


- (void) reloadData
{
    [_graphicEQView reloadData];
}


#pragma mark - IBActions

- (IBAction) flatten:(id)sender
{
    [_graphicEQView flatten];
}


@end

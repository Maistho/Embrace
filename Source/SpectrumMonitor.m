// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import "SpectrumMonitor.h"
#import "HugSpectrumAnalyzer.h"
#import "Player.h"

#import <QuartzCore/QuartzCore.h>

// Displayed levels fall at most this fast, in dB per second
static const float sReleaseRate = 30;

// With no samples for this long, playback has stopped or the effect left the chain
static const CFTimeInterval sSilenceTimeout = 0.25;

// Time constant of averageInputLevels
static const CFTimeInterval sAverageTime = 3.0;

// Levels at or below this count as no signal for hasLevels
static const float sFloor = -90;


@implementation SpectrumMonitor {
    __weak Effect   *_effect;
    __weak NSWindow *_window;
    __weak NSView   *_view;

    CADisplayLink *_displayLink;
    CFTimeInterval _lastTickTime;
    CFTimeInterval _lastSamplesTime;

    HugSpectrumAnalyzer *_inputAnalyzer;
    HugSpectrumAnalyzer *_outputAnalyzer;

    double *_frequencies;
    float   _levelOffset;

    float *_measuredInputLevels;
    float *_measuredOutputLevels;
    float *_inputLevels;
    float *_outputLevels;
    float *_averagePower;
    float *_averageLevels;
}


- (instancetype) initWithEffect:(Effect *)effect window:(NSWindow *)window view:(NSView *)view
{
    if ((self = [super init])) {
        _effect = effect;
        _window = window;
        _view   = view;

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(_windowDidBecomeMain:) name:NSWindowDidBecomeMainNotification object:window];
        [nc addObserver:self selector:@selector(_windowVisibilityDidChange:) name:NSWindowDidChangeOcclusionStateNotification object:window];
        [nc addObserver:self selector:@selector(_windowVisibilityDidChange:) name:NSWindowWillCloseNotification object:window];
    }

    return self;
}


- (void) dealloc
{
    [self invalidate];
    [self _freeLevels];

    HugSpectrumAnalyzerFree(_inputAnalyzer);
    HugSpectrumAnalyzerFree(_outputAnalyzer);
}


- (void) invalidate
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self _setActive:NO];
}


- (void) _freeLevels
{
    free(_frequencies);
    free(_measuredInputLevels);
    free(_measuredOutputLevels);
    free(_inputLevels);
    free(_outputLevels);
    free(_averagePower);
    free(_averageLevels);
}


- (void) setCenterFrequencies:(const double *)frequencies count:(NSInteger)count levelOffset:(float)levelOffset
{
    [self _freeLevels];

    _count       = MAX(count, 0);
    _levelOffset = levelOffset;

    _frequencies          = calloc(_count + 1, sizeof(double));
    _measuredInputLevels  = calloc(_count + 1, sizeof(float));
    _measuredOutputLevels = calloc(_count + 1, sizeof(float));
    _inputLevels          = calloc(_count + 1, sizeof(float));
    _outputLevels         = calloc(_count + 1, sizeof(float));
    _averagePower         = calloc(_count + 1, sizeof(float));
    _averageLevels        = calloc(_count + 1, sizeof(float));

    if (frequencies && _count) memcpy(_frequencies, frequencies, _count * sizeof(double));

    [self _resetLevels];
}


- (const float *) inputLevels        { return _inputLevels;   }
- (const float *) outputLevels       { return _outputLevels;  }
- (const float *) averageInputLevels { return _averageLevels; }


#pragma mark - Activation

- (void) _windowDidBecomeMain:(NSNotification *)note
{
    // With several editor windows open, the frontmost one shows the spectrum
    [[Player sharedInstance] setSpectrumEffect:_effect];
    [self _updateActive:nil];
}


- (void) _windowVisibilityDidChange:(NSNotification *)note
{
    [self _updateActive:note];
}


- (void) _updateActive:(NSNotification *)note
{
    NSWindow *window = _window;

    BOOL isClosing = [[note name] isEqualToString:NSWindowWillCloseNotification];
    BOOL isActive  = !isClosing && [window isVisible] && ([window occlusionState] & NSWindowOcclusionStateVisible);

    [self _setActive:isActive];
}


- (void) _setActive:(BOOL)active
{
    Player *player = [Player sharedInstance];
    Effect *effect = _effect;

    if (active && effect) {
        if (![player spectrumEffect]) {
            [player setSpectrumEffect:effect];
        }

        if (!_displayLink) {
            _displayLink = [_view displayLinkWithTarget:self selector:@selector(_handleDisplayLink:)];
            [_displayLink setPreferredFrameRateRange:CAFrameRateRangeMake(30, 60, 60)];
            [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

            _lastTickTime = 0;
        }

    } else {
        if (effect && [player spectrumEffect] == effect) {
            [player setSpectrumEffect:nil];
        }

        [_displayLink invalidate];
        _displayLink = nil;

        [self _resetLevels];

        if (_updateHandler) _updateHandler(self);
    }
}


#pragma mark - Levels

- (void) _resetLevels
{
    HugSpectrumAnalyzerReset(_inputAnalyzer);
    HugSpectrumAnalyzerReset(_outputAnalyzer);

    for (NSInteger i = 0; i < _count; i++) {
        _measuredInputLevels[i]  = -INFINITY;
        _measuredOutputLevels[i] = -INFINITY;
        _inputLevels[i]   = -INFINITY;
        _outputLevels[i]  = -INFINITY;
        _averagePower[i]  = 0;
        _averageLevels[i] = -INFINITY;
    }

    _hasLevels = NO;
}


- (void) _handleDisplayLink:(CADisplayLink *)displayLink
{
    CFTimeInterval now = [displayLink targetTimestamp];
    CFTimeInterval elapsed = _lastTickTime ? (now - _lastTickTime) : 0;
    _lastTickTime = now;

    Player *player = [Player sharedInstance];
    Effect *effect = _effect;

    __block BOOL gotSamples = NO;

    if (effect && [player spectrumEffect] == effect) {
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

    if (!_count) return;

    if (gotSamples) {
        CFTimeInterval sinceLastSamples = _lastSamplesTime ? (now - _lastSamplesTime) : 0;
        _lastSamplesTime = now;

        if (_inputAnalyzer) {
            HugSpectrumAnalyzerGetBandLevels(_inputAnalyzer, _frequencies, _count, _measuredInputLevels);
        }

        if (_outputAnalyzer) {
            HugSpectrumAnalyzerGetBandLevels(_outputAnalyzer, _frequencies, _count, _measuredOutputLevels);
        }

        float amount = 1 - exp(-MIN(sinceLastSamples, sSilenceTimeout) / sAverageTime);

        for (NSInteger i = 0; i < _count; i++) {
            if (_inputAnalyzer)  _measuredInputLevels[i]  += _levelOffset;
            if (_outputAnalyzer) _measuredOutputLevels[i] += _levelOffset;

            float power = powf(10, _measuredInputLevels[i] / 10);
            _averagePower[i] += (power - _averagePower[i]) * amount;
            _averageLevels[i] = _averagePower[i] > 0 ? 10 * log10f(_averagePower[i]) : -INFINITY;
        }

    } else if ((now - _lastSamplesTime) > sSilenceTimeout) {
        // Keep the last analysis between render callbacks, which can be
        // further apart than display frames. Past the timeout, let it fall.
        HugSpectrumAnalyzerReset(_inputAnalyzer);
        HugSpectrumAnalyzerReset(_outputAnalyzer);

        for (NSInteger i = 0; i < _count; i++) {
            _measuredInputLevels[i]  = -INFINITY;
            _measuredOutputLevels[i] = -INFINITY;
        }
    }

    float release = sReleaseRate * elapsed;
    BOOL hasLevels = NO;

    for (NSInteger i = 0; i < _count; i++) {
        _inputLevels[i]  = MAX(_measuredInputLevels[i],  _inputLevels[i]  - release);
        _outputLevels[i] = MAX(_measuredOutputLevels[i], _outputLevels[i] - release);

        if (_inputLevels[i] > sFloor || _outputLevels[i] > sFloor) hasLevels = YES;
    }

    _hasLevels = hasLevels;

    if (_updateHandler) _updateHandler(self);
}


@end

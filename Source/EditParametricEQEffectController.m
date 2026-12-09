// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import "EditParametricEQEffectController.h"
#import "Effect.h"
#import "ParametricEQEditorView.h"
#import "ParametricEQUnit.h"
#import "ParametricEQView.h"
#import "SpectrumMonitor.h"


@implementation EditParametricEQEffectController {
    ParametricEQEditorView *_editorView;
    SpectrumMonitor *_spectrumMonitor;

    AUParameterObserverToken _parameterObserverToken;
    BOOL _needsReload;

    BOOL _bypassBeforeCompare;
    BOOL _loadingWindow;
}


- (void) dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_spectrumMonitor invalidate];

    if (_parameterObserverToken) {
        [[[[self effect] audioUnit] parameterTree] removeParameterObserver:_parameterObserverToken];
    }
}


- (NSString *) windowNibName
{
    return nil;
}


// Without a nib name, NSWindowController never calls -loadWindow on its own
- (NSWindow *) window
{
    if (![super window] && !_loadingWindow) {
        _loadingWindow = YES;
        [self windowWillLoad];
        [self loadWindow];
        _loadingWindow = NO;

        if ([super window]) [self windowDidLoad];
    }

    return [super window];
}


- (void) loadWindow
{
    NSWindowStyleMask styleMask = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;

    NSWindow *window = [[NSWindow alloc] initWithContentRect: CGRectMake(0, 0, 860, 480)
                                                   styleMask: styleMask
                                                     backing: NSBackingStoreBuffered
                                                       defer: YES];

    [window setContentMinSize:CGSizeMake(720, 400)];
    [window setReleasedWhenClosed:NO];
    [window setTabbingMode:NSWindowTabbingModeDisallowed];
    [window center];

    _editorView = [[ParametricEQEditorView alloc] initWithFrame:[[window contentView] bounds]];
    [_editorView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [window setContentView:_editorView];

    [self setWindow:window];
}


- (void) windowDidLoad
{
    [super windowDidLoad];

    NSWindow *window = [self window];
    AUAudioUnit *audioUnit = [[self effect] audioUnit];

    if ([audioUnit isKindOfClass:[ParametricEQUnit class]]) {
        [_editorView setUnit:(ParametricEQUnit *)audioUnit];
    }

    [_editorView setUndoManager:[window undoManager]];

    __weak EditParametricEQEffectController *weakSelf = self;

    [_editorView setCompareHandler:^(BOOL comparing) {
        [weakSelf _setComparing:comparing];
    }];

    // Reload when the unit changes elsewhere: presets, restoring defaults
    _parameterObserverToken = [[audioUnit parameterTree] tokenByAddingParameterObserver:^(AUParameterAddress address, AUValue value) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf _setNeedsReload];
        });
    }];

    [self _setupSpectrum];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_windowWillClose:) name:NSWindowWillCloseNotification object:window];
}


- (void) _setupSpectrum
{
    NSInteger count = [ParametricEQView spectrumBandCount];

    double *frequencies = calloc(count, sizeof(double));
    for (NSInteger i = 0; i < count; i++) {
        frequencies[i] = [ParametricEQView spectrumFrequencyAtIndex:i];
    }

    _spectrumMonitor = [[SpectrumMonitor alloc] initWithEffect:[self effect] window:[self window] view:[_editorView graphView]];

    // Sixth-octave bands, shown at the level of octave bands
    [_spectrumMonitor setCenterFrequencies:frequencies count:count levelOffset:10 * log10f(6)];
    free(frequencies);

    __weak ParametricEQEditorView *editorView = _editorView;

    [_spectrumMonitor setUpdateHandler:^(SpectrumMonitor *monitor) {
        if ([monitor hasLevels]) {
            [editorView setSpectrumInputLevels:[monitor inputLevels] outputLevels:[monitor outputLevels] averageInputLevels:[monitor averageInputLevels]];
        } else {
            [editorView setSpectrumInputLevels:NULL outputLevels:NULL averageInputLevels:NULL];
        }
    }];
}


- (void) _setNeedsReload
{
    if (_needsReload) return;
    _needsReload = YES;

    // Coalesce the burst of parameter changes from one edit
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_needsReload = NO;
        [self->_editorView reloadData];
    });
}


- (void) _windowWillClose:(NSNotification *)note
{
    // Never leave the music soloed or bypassed behind a closed window
    [_editorView stopListening];
}


- (void) _setComparing:(BOOL)comparing
{
    Effect *effect = [self effect];

    if (comparing) {
        _bypassBeforeCompare = [effect bypass];
        [effect setBypass:YES];
    } else {
        [effect setBypass:_bypassBeforeCompare];
    }
}


- (void) reloadData
{
    [_editorView reloadData];
}


@end

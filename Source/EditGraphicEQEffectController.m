// (c) 2014-2024 Ricci Adams
// MIT License (or) 1-clause BSD License

#import "EditGraphicEQEffectController.h"
#import "Effect.h"
#import "EffectAdditions.h"
#import "EffectType.h"
#import "GraphicEQView.h"
#import "SpectrumMonitor.h"

#import <AudioUnit/AUCocoaUIView.h>

@interface EditGraphicEQEffectController ()

@property (nonatomic, weak) IBOutlet NSVisualEffectView *backgroundView;
@property (nonatomic, weak) IBOutlet GraphicEQView *graphicEQView;

@end


@implementation EditGraphicEQEffectController {
    SpectrumMonitor *_spectrumMonitor;
}


- (void) dealloc
{
    [_spectrumMonitor invalidate];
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

    [self _setupSpectrum];
}


- (void) _setupSpectrum
{
    NSInteger bandCount = [_graphicEQView numberOfBands];

    double centers[31];
    for (NSInteger i = 0; i < MIN(bandCount, 31); i++) {
        centers[i] = [_graphicEQView centerFrequencyForBandAtIndex:i];
    }

    _spectrumMonitor = [[SpectrumMonitor alloc] initWithEffect:[self effect] window:[self window] view:_graphicEQView];

    // Show third-octave bands at the level of an octave band with the same
    // spectral density, so typical music sits at the same height in both EQs
    [_spectrumMonitor setCenterFrequencies:centers count:MIN(bandCount, 31) levelOffset:10 * log10f(bandCount == 31 ? 3 : 1)];

    __weak GraphicEQView *graphicEQView = _graphicEQView;

    [_spectrumMonitor setUpdateHandler:^(SpectrumMonitor *monitor) {
        if ([monitor hasLevels] && [monitor count] == [graphicEQView numberOfBands]) {
            [graphicEQView setSpectrumInputLevels:[monitor inputLevels] outputLevels:[monitor outputLevels]];
        } else {
            [graphicEQView setSpectrumInputLevels:NULL outputLevels:NULL];
        }
    }];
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

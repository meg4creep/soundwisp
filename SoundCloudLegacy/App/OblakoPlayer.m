// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoLocalization.h"
#import "OblakoPlayer.h"
#import "OblakoComments.h"
#import "OblakoLibrary.h"
#import "OblakoNetwork.h"
#import "OblakoOffline.h"
#import "OblakoPlaylists.h"
#import "OblakoPreferences.h"
#import "OblakoWebJob.h"
#import "YZStreamProxy.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>

static NSURL *TrackURL(NSDictionary *entry)
{
    id address = [entry objectForKey:@"url"];
    return [address isKindOfClass:[NSString class]] ? OblakoPublicTrackURL([NSURL URLWithString:address]) : nil;
}

typedef enum {
    OblakoRepeatOff,
    OblakoRepeatAll,
    OblakoRepeatOne
} OblakoRepeat;

static NSString *const ShuffleKey = @"soundwisp.shuffle";
static NSString *const RepeatKey = @"soundwisp.repeat";

static double Seconds(CMTime time)
{
    double value = CMTimeGetSeconds(time);
    return isfinite(value) && value > 0 ? value : 0;
}

static double BufferedAudioAhead(NSArray *ranges, CMTime playhead)
{
    double position = Seconds(playhead);
    for (NSValue *value in ranges) {
        CMTimeRange range = [value CMTimeRangeValue];
        double start = CMTimeGetSeconds(range.start);
        double end = CMTimeGetSeconds(CMTimeRangeGetEnd(range));
        if (isfinite(start) && isfinite(end) && start <= position && end > position)
            return end - position;
    }
    return 0;
}

static NSString *Clock(double seconds)
{
    unsigned long whole = (unsigned long)MIN(seconds, 359999.0);
    return [NSString stringWithFormat:@"%lu:%02lu", whole / 60, whole % 60];
}

static UIButton *Button(id target, SEL action, CGFloat size)
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:size];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button setTitleColor:[UIColor colorWithWhite:0.39 alpha:1] forState:UIControlStateDisabled];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

static UIImage *PlayPauseIcon(BOOL pause, UIColor *color)
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24, 24), NO, 0);
    [color setFill];
    if (pause) {
        UIRectFill(CGRectMake(6, 4, 4, 16));
        UIRectFill(CGRectMake(14, 4, 4, 16));
    } else {
        UIBezierPath *path = [UIBezierPath bezierPath];
        [path moveToPoint:CGPointMake(7, 3)];
        [path addLineToPoint:CGPointMake(21, 12)];
        [path addLineToPoint:CGPointMake(7, 21)];
        [path closePath];
        [path fill];
    }
    UIImage *icon = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return icon;
}

static UIImage *SkipIcon(BOOL forward, UIColor *color)
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(23, 20), NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!forward) {
        CGContextTranslateCTM(context, 23, 0);
        CGContextScaleCTM(context, -1, 1);
    }
    [color setFill];
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(3, 3)];
    [path addLineToPoint:CGPointMake(15, 10)];
    [path addLineToPoint:CGPointMake(3, 17)];
    [path closePath];
    [path fill];
    UIRectFill(CGRectMake(17, 3, 3, 14));
    UIImage *icon = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return icon;
}

static UILabel *Label(UIFont *font, UIColor *color)
{
    UILabel *label = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
    label.backgroundColor = [UIColor clearColor];
    label.textColor = color;
    label.textAlignment = UITextAlignmentCenter;
    label.font = font;
    return label;
}

@interface OblakoPlayer () <OblakoWebJobDelegate>
@end

@implementation OblakoPlayer {
    NSArray *_tracks, *_order;
    NSUInteger _cursor;
    BOOL _shuffle;
    OblakoRepeat _repeat;
    OblakoWebJob *_source;
    AVPlayer *_player;
    NSTimer *_timer;
    unsigned _mediaID, _stream, _generation;
    OblakoAudioMode _audioMode;
    BOOL _metadataSent, _bufferSent, _approved, _wantsPlayback, _ended, _interrupted, _wasPlaying;
    CFTimeInterval _bufferDeadline, _lastAdvance, _lastResume;
    CFTimeInterval _selectionTime;
    unsigned _playbackJobID;
    BOOL _loggedFirstAdvance, _retriedStartup;
    double _samplePosition;
    NSInteger _lastItemStatus, _lastBufferState;
    NSString *_message;
    NSURL *_artworkTrack;
    NSOperation *_artworkOperation;
    UIImage *_artwork;
    MPMediaItemArtwork *_nowPlayingArtwork;
    NSString *_resolvedArtist;
    double _publishedDuration;
    BOOL _remoteControlsRegistered;
    NSUInteger _artworkGeneration;
    OblakoCommentPage *_commentPage;
    BOOL _automaticCommentsRequested, _playerVisible, _commentSeeking;
    NSUInteger _seekGeneration;
    double _commentPosition;
    CFTimeInterval _commentExpires;
    UIView *_commentCard;
    UILabel *_commentAuthor, *_commentBody;
    NSDictionary *_visibleComment;

    UIScrollView *_scroll;
    UIImageView *_art;
    CAGradientLayer *_shade;
    UILabel *_trackTitle, *_artist, *_position, *_duration, *_status;
    UIButton *_previous, *_next, *_toggle, *_shuffleButton, *_repeatButton, *_add, *_share, *_comments;
    UISlider *_slider;
    UIActivityIndicatorView *_activity;
}

- (void)loadView
{
    UIView *background = [[[UIView alloc] initWithFrame:[[UIScreen mainScreen] applicationFrame]] autorelease];
    self.view = background;
    _art = [[[UIImageView alloc] initWithImage:_artwork] autorelease];
    _art.contentMode = UIViewContentModeScaleAspectFill;
    _art.clipsToBounds = YES;
    _art.isAccessibilityElement = NO;
    [background addSubview:_art];
    _shade = [CAGradientLayer layer];
    _shade.locations = @[@0.0, @0.22, @1.0];
    [background.layer addSublayer:_shade];
    _scroll = [[[UIScrollView alloc] initWithFrame:background.bounds] autorelease];
    _scroll.backgroundColor = [UIColor clearColor];
    _scroll.delaysContentTouches = NO;
    [background addSubview:_scroll];
    UIColor *secondary = OblakoSecondaryTextColor();
    _trackTitle = Label([UIFont boldSystemFontOfSize:23], [UIColor whiteColor]);
    _trackTitle.numberOfLines = 2;
    _trackTitle.shadowOffset = CGSizeMake(0, 1);
    _artist = Label([UIFont systemFontOfSize:14], secondary);
    _artist.adjustsFontSizeToFitWidth = YES;
    _position = Label([UIFont systemFontOfSize:12], secondary);
    _position.textAlignment = UITextAlignmentLeft;
    _duration = Label([UIFont systemFontOfSize:12], secondary);
    _duration.textAlignment = UITextAlignmentRight;
    _status = Label([UIFont systemFontOfSize:13], secondary);
    _status.numberOfLines = 2;

    _previous = Button(self, @selector(previous), 16);
    _toggle = Button(self, @selector(toggle), 24);
    [_toggle setImage:PlayPauseIcon(NO, [UIColor whiteColor]) forState:UIControlStateNormal];
    [_toggle setImage:PlayPauseIcon(YES, [UIColor whiteColor]) forState:UIControlStateSelected];
    [_toggle setImage:PlayPauseIcon(NO, [UIColor colorWithWhite:1 alpha:0.45]) forState:UIControlStateDisabled];
    _toggle.backgroundColor = [UIColor colorWithRed:0.74 green:0.27 blue:0.06 alpha:1];
    _toggle.layer.cornerRadius = 27;
    _next = Button(self, @selector(next), 16);
    _shuffleButton = Button(self, @selector(toggleShuffle), 12);
    _repeatButton = Button(self, @selector(cycleRepeat), 12);
    _shuffleButton.layer.cornerRadius = _repeatButton.layer.cornerRadius = 6;
    _repeatButton.titleLabel.adjustsFontSizeToFitWidth = YES;
    _repeatButton.titleLabel.minimumFontSize = 10;
    _add = Button(self, @selector(addToPlaylist), 13);
    _share = Button(self, @selector(shareTrack), 13);
    _comments = Button(self, @selector(showComments), 13);
    _add.layer.cornerRadius = _share.layer.cornerRadius = _comments.layer.cornerRadius = 8;
    _slider = [[[UISlider alloc] initWithFrame:CGRectZero] autorelease];
    _slider.continuous = NO;
    [_slider addTarget:self action:@selector(seek) forControlEvents:UIControlEventValueChanged];
    _activity = [[[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite] autorelease];

    for (UIView *view in @[_trackTitle, _artist, _position, _duration, _status, _previous, _toggle, _next,
        _shuffleButton, _repeatButton, _add, _share, _comments, _slider, _activity])
        [_scroll addSubview:view];
    _commentCard = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    _commentCard.layer.cornerRadius = 8;
    _commentCard.hidden = YES;
    _commentCard.userInteractionEnabled = NO;
    _commentCard.isAccessibilityElement = YES;
    [_scroll addSubview:_commentCard];
    _commentAuthor = Label([UIFont boldSystemFontOfSize:13], [UIColor whiteColor]);
    _commentBody = Label([UIFont systemFontOfSize:14], [UIColor whiteColor]);
    _commentBody.numberOfLines = 2;
    for (UILabel *label in @[_commentAuthor, _commentBody]) {
        label.isAccessibilityElement = NO;
        label.textAlignment = UITextAlignmentLeft;
        label.lineBreakMode = UILineBreakModeTailTruncation;
        [_commentCard addSubview:label];
    }

    [self applyAppearance];
    [self languageChanged:nil];
}

- (void)languageChanged:(NSNotification *)note
{
    (void)note;
    self.title = OblakoL(@"player");
    _previous.accessibilityLabel = OblakoL(@"previous-track");
    _next.accessibilityLabel = OblakoL(@"next-track");
    _slider.accessibilityLabel = OblakoL(@"playback-position");
    [_shuffleButton setTitle:OblakoL(@"shuffle-button") forState:UIControlStateNormal];
    _shuffleButton.accessibilityLabel = OblakoL(@"shuffle");
    _repeatButton.accessibilityLabel = OblakoL(@"repeat");
    [_add setTitle:OblakoL(@"add-to-button") forState:UIControlStateNormal];
    _add.accessibilityLabel = OblakoL(@"add-to-playlist");
    [_share setTitle:OblakoL(@"share") forState:UIControlStateNormal];
    _share.accessibilityLabel = OblakoL(@"share-link");
    [_comments setTitle:OblakoL(@"comments") forState:UIControlStateNormal];
    _comments.accessibilityLabel = OblakoL(@"soundcloud-comments");
    if (_visibleComment)
        [self updateCommentText];
    OblakoStyleNavigation(self.navigationController);
    [self publishNowPlaying];
    [self refresh];
}

- (void)applyAppearance
{
    BOOL light = OblakoLightTheme();
    CGFloat tint = light ? 1 : 0;
    self.view.backgroundColor = light ? OblakoBackgroundColor() : [UIColor colorWithRed:0.23 green:0.12 blue:0.09 alpha:1];
    _shade.colors = @[(id)[UIColor colorWithWhite:tint alpha:0.12].CGColor,
        (id)[UIColor colorWithWhite:tint alpha:light ? 0.77 : 0.63].CGColor,
        (id)[UIColor colorWithWhite:tint alpha:light ? 0.96 : 0.88].CGColor];
    _scroll.indicatorStyle = light ? UIScrollViewIndicatorStyleBlack : UIScrollViewIndicatorStyleWhite;
    _activity.activityIndicatorViewStyle = light ? UIActivityIndicatorViewStyleGray : UIActivityIndicatorViewStyleWhite;
    UIColor *text = OblakoTextColor(), *accent = OblakoAccentColor();
    UIColor *secondary = light ? OblakoSecondaryTextColor() : [UIColor colorWithWhite:0.9 alpha:1];
    UIColor *disabled = [UIColor colorWithWhite:light ? 0.47 : 0.39 alpha:1];
    UIColor *glass = [UIColor colorWithWhite:light ? 1 : 0.06 alpha:0.79];
    _trackTitle.textColor = text;
    _trackTitle.shadowColor = light ? nil : [UIColor blackColor];
    for (UILabel *label in @[_artist, _position, _duration, _status])
        label.textColor = secondary;
    for (UIButton *button in @[_shuffleButton, _repeatButton, _add, _share, _comments]) {
        button.backgroundColor = glass;
        [button setTitleColor:text forState:UIControlStateNormal];
        [button setTitleColor:disabled forState:UIControlStateDisabled];
    }
    [_shuffleButton setTitleColor:accent forState:UIControlStateSelected];
    [_repeatButton setTitleColor:accent forState:UIControlStateSelected];
    [_previous setImage:SkipIcon(NO, text) forState:UIControlStateNormal];
    [_previous setImage:SkipIcon(NO, disabled) forState:UIControlStateDisabled];
    [_next setImage:SkipIcon(YES, text) forState:UIControlStateNormal];
    [_next setImage:SkipIcon(YES, disabled) forState:UIControlStateDisabled];
    _commentCard.backgroundColor = [UIColor colorWithWhite:light ? 1 : 0.08 alpha:0.96];
    _commentAuthor.textColor = accent;
    _commentBody.textColor = text;
    _slider.minimumTrackTintColor = accent;
    _slider.maximumTrackTintColor = [UIColor colorWithWhite:light ? 0.61 : 0.26 alpha:1];
}

- (id)init
{
    self = [super init];
    if (self) {
        self.title = OblakoL(@"player");
        NSUserDefaults *settings = [NSUserDefaults standardUserDefaults];
        _shuffle = [settings boolForKey:ShuffleKey];
        NSInteger repeat = [settings integerForKey:RepeatKey];
        _repeat = repeat >= OblakoRepeatOff && repeat <= OblakoRepeatOne ? (OblakoRepeat)repeat : OblakoRepeatOff;
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(languageChanged:) name:OblakoLanguageChanged object:nil];
        [center addObserver:self selector:@selector(applicationResigned:) name:UIApplicationWillResignActiveNotification object:nil];
        [center addObserver:self selector:@selector(ended:) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
        [center addObserver:self selector:@selector(failedToFinish:) name:AVPlayerItemFailedToPlayToEndTimeNotification object:nil];
        [center addObserver:self selector:@selector(interrupted:) name:@"AVAudioSessionInterruptionNotification" object:nil];
    }
    return self;
}

// iOS 5 may unload a tab's view while audio remains active.
- (void)viewDidUnload
{
    [super viewDidUnload];
    _scroll = nil;
    _art = nil;
    _shade = nil;
    _trackTitle = _artist = _position = _duration = _status = nil;
    _previous = _next = _toggle = _shuffleButton = _repeatButton = _add = _share = _comments = nil;
    _slider = nil;
    _activity = nil;
    _commentCard = nil;
    _commentAuthor = _commentBody = nil;
    [self hideComment];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self applyAppearance];
    [self refresh];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    _playerVisible = YES;
    if (_remoteControlsRegistered)
        [self becomeFirstResponder];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    _playerVisible = NO;
    [self hideComment];
}

- (void)applicationResigned:(NSNotification *)note
{
    (void)note;
    [self hideComment];
}

- (BOOL)canBecomeFirstResponder
{
    return YES;
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    _art.frame = _shade.frame = _scroll.frame = bounds;
    CGFloat width = bounds.size.width;
    CGFloat height = MAX(bounds.size.height, 362);
    CGFloat column = MIN(width - 32, 440);
    CGFloat x = (width - column) / 2;
    CGFloat mid = width / 2;
    CGFloat y = height - 250;
    _trackTitle.frame = CGRectMake(x, y, column, 54);
    _artist.frame = CGRectMake(x, y + 55, column, 20);
    _slider.frame = CGRectMake(x, y + 79, column, 28);
    _position.frame = CGRectMake(x + 2, y + 105, 65, 17);
    _duration.frame = CGRectMake(x + column - 67, y + 105, 65, 17);
    _shuffleButton.frame = CGRectMake(mid - 142, y + 131, 60, 48);
    _previous.frame = CGRectMake(mid - 79, y + 128, 48, 54);
    _toggle.frame = CGRectMake(mid - 27, y + 128, 54, 54);
    _next.frame = CGRectMake(mid + 31, y + 128, 48, 54);
    _repeatButton.frame = CGRectMake(mid + 82, y + 131, 60, 48);
    CGFloat action = _comments.hidden ? (column - 8) / 2 : (column - 16) / 3;
    _add.frame = CGRectMake(x, y + 187, action, 44);
    _share.frame = CGRectMake(x + action + 8, y + 187, action, 44);
    _comments.frame = CGRectMake(x + 2 * (action + 8), y + 187, action, 44);
    _activity.frame = CGRectMake(x, y - 24, 20, 20);
    _status.frame = CGRectMake(x + 20, y - 31, column - 40, 33);
    _commentCard.frame = CGRectMake(x, y - 104, column, 64);
    _commentAuthor.frame = CGRectMake(12, 4, column - 24, 19);
    _commentBody.frame = CGRectMake(12, 24, column - 24, 35);
    _scroll.contentSize = CGSizeMake(width, height);
}

- (NSUInteger)trackIndex
{
    return _cursor < [_order count] ? [[_order objectAtIndex:_cursor] unsignedIntegerValue] : NSNotFound;
}

- (NSDictionary *)entry
{
    NSUInteger index = [self trackIndex];
    return index < [_tracks count] ? [_tracks objectAtIndex:index] : nil;
}

- (void)orderStartingAt:(NSUInteger)index
{
    NSMutableArray *order = [NSMutableArray arrayWithCapacity:[_tracks count]];
    for (NSUInteger i = 0; i < [_tracks count]; ++i)
        [order addObject:[NSNumber numberWithUnsignedInteger:i]];
    _cursor = index;
    if (_shuffle) {
        [order exchangeObjectAtIndex:0 withObjectAtIndex:index];
        for (NSUInteger i = [order count] - 1; i > 1; --i) {
            NSUInteger other = 1 + arc4random_uniform((uint32_t)i);
            [order exchangeObjectAtIndex:i withObjectAtIndex:other];
        }
        _cursor = 0;
    }
    [_order release];
    _order = [order copy];
}

- (NSUInteger)neighbor:(NSInteger)direction
{
    NSInteger count = (NSInteger)[_order count];
    if (count < 2)
        return NSNotFound;
    NSInteger candidate = (NSInteger)_cursor + direction;
    if (candidate < 0 || candidate >= count) {
        if (_repeat != OblakoRepeatAll)
            return NSNotFound;
        candidate = candidate < 0 ? count - 1 : 0;
    }
    return (NSUInteger)candidate;
}

- (BOOL)playTracks:(NSArray *)tracks atIndex:(NSUInteger)index
{
    if (index >= [tracks count])
        return NO;
    NSDictionary *selected = [tracks objectAtIndex:index];
    if (!TrackURL(selected) && !OblakoOfflineTrackURL(selected))
        return NO;
    NSArray *copy = [tracks copy];
    [_tracks release];
    _tracks = copy;
    [self orderStartingAt:index];
    (void)self.view;
    [self startTrack];
    return YES;
}

- (void)stopClock
{
    [_timer invalidate];
    [_timer release];
    _timer = nil;
}

- (void)clearPlayer
{
    [self hideComment];
    _commentPosition = -0.001;
    _commentSeeking = NO;
    ++_seekGeneration;
    AVPlayer *oldPlayer = _player;
    _player = nil;
    [oldPlayer pause];
    [oldPlayer release];
    if (_stream)
        [[YZStreamProxy shared] releaseStream:_stream generation:_generation];
    _stream = _generation = _mediaID = 0;
    _metadataSent = _bufferSent = NO;
    _lastItemStatus = _lastBufferState = -1;
    _lastAdvance = 0;
    _samplePosition = 0;
}

- (void)cancelSource
{
    [_source cancel];
    [_source release];
    _source = nil;
}

- (void)setMessage:(NSString *)message
{
    if (![_message isEqualToString:message]) {
        [_message release];
        _message = [message copy];
    }
}

- (void)showArtworkForTrack:(NSURL *)track
{
    if ((!track && !_artworkTrack) || [track isEqual:_artworkTrack])
        return;
    [_artworkTrack release];
    _artworkTrack = [track copy];
    [_artworkOperation cancel];
    [_artworkOperation release];
    _artworkOperation = nil;
    [_artwork release];
    _artwork = nil;
    _art.image = nil;
    [_nowPlayingArtwork release];
    _nowPlayingArtwork = nil;
    [_resolvedArtist release];
    _resolvedArtist = nil;
    NSUInteger generation = ++_artworkGeneration;
    if (!track)
        return;
    _artworkOperation = [OblakoFetchTrackMetadata(track, ^(NSString *title, NSString *artist, NSURL *thumbnail) {
        (void)title;
        if (generation != _artworkGeneration)
            return;
        [_artworkOperation release];
        _artworkOperation = nil;
        id savedArtist = [[self entry] objectForKey:@"artist"];
        if ([artist length] && (![savedArtist isKindOfClass:[NSString class]] || ![savedArtist length])) {
            _resolvedArtist = [artist copy];
            [self publishNowPlaying];
        }
        if (!thumbnail)
            return;
        _artworkOperation = [OblakoFetchArtworkData(thumbnail, ^(NSData *data) {
            if (generation != _artworkGeneration)
                return;
            [_artworkOperation release];
            _artworkOperation = nil;
            if (!data)
                return;
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
                @autoreleasepool {
                    CGImageRef image = OblakoCreateArtworkThumbnail(data, 720);
                    if (image) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (generation == _artworkGeneration) {
                                _artwork = [[UIImage alloc] initWithCGImage:image];
                                _art.image = _artwork;
                                _nowPlayingArtwork = [[MPMediaItemArtwork alloc] initWithImage:_artwork];
                                [self publishNowPlaying];
                            }
                            CGImageRelease(image);
                        });
                    }
                }
            });
        }) retain];
    }) retain];
}

- (void)startTrack
{
    _retriedStartup = NO;
    [self startTrackAttempt];
}

- (void)startTrackAttempt
{
    _selectionTime = CACurrentMediaTime();
    _playbackJobID = 0;
    _loggedFirstAdvance = NO;
    _publishedDuration = 0;
    [self cancelSource];
    [self clearPlayer];
    [self stopClock];
    _approved = _wantsPlayback = _ended = _interrupted = _wasPlaying = NO;
    [[MPNowPlayingInfoCenter defaultCenter] setNowPlayingInfo:nil];
    [self setMessage:nil];

    NSDictionary *entry = [self entry];
    NSURL *track = TrackURL(entry);
    [self prepareCommentsForTrack:track];
    [self requestTimedComments];
    NSURL *file = OblakoOfflineTrackURL(entry);
    if (file) {
        [self showArtworkForTrack:nil];
        _player = [[AVPlayer alloc] initWithURL:file];
        _approved = YES;
        [self resume];
        if (!_approved)
            return;
    } else if (track) {
        _source = [[OblakoWebJob alloc] initWithTrackURL:track delegate:self];
        [_source startAt:_selectionTime];
        _playbackJobID = _source.jobID;
        [self showArtworkForTrack:track];
    } else {
        [self fail:[entry objectForKey:@"offlineFile"] ? @"local-file-unavailable" : @"track-link-unavailable"];
        [self showArtworkForTrack:nil];
        return;
    }
    _timer = [[NSTimer timerWithTimeInterval:0.25 target:self selector:@selector(updatePlayback:)
        userInfo:nil repeats:YES] retain];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    [self refresh];
}

- (void)logPlaybackStage:(NSString *)stage
{
    if (_playbackJobID)
        OblakoNetworkLog([NSString stringWithFormat:OblakoL(@"log-playback-stage"),
            _playbackJobID, (CACurrentMediaTime() - _selectionTime) * 1000, stage]);
}

- (BOOL)retryStartup
{
    if (!_approved || !_wantsPlayback || _loggedFirstAdvance || _retriedStartup || !TrackURL([self entry]))
        return NO;
    _retriedStartup = YES;
    [self logPlaybackStage:OblakoL(@"log-retry-before-progress")];
    [self startTrackAttempt];
    return YES;
}

- (void)fail:(NSString *)message
{
    OblakoNetworkLog([NSString stringWithFormat:OblakoL(@"log-player-message"), OblakoL(message)]);
    [self cancelSource];
    [self clearPlayer];
    [self stopClock];
    _approved = _wantsPlayback = _wasPlaying = NO;
    [self clearNowPlaying];
    [self setMessage:message];
    [self refresh];
}

- (void)webJob:(OblakoWebJob *)job failed:(NSString *)message
{
    if (job == _source)
        [self fail:message];
}

- (void)webJobWillRetry:(OblakoWebJob *)job
{
    if (job == _source)
        [self clearPlayer];
}

- (void)webJob:(OblakoWebJob *)job mediaRequest:(const yozora_media_request *)request
{
    if (job != _source)
        return;
    if (request->command == YOZORA_MEDIA_OPEN) {
        [self clearPlayer];
        _audioMode = OblakoPreferredAudioMode();
        NSURL *local = [[YZStreamProxy shared] proxiedURLForRequest:request stream:&_stream generation:&_generation];
        if (!local) {
            [self logPlaybackStage:OblakoL(@"log-proxy-open-error")];
            [job reportMedia:request->id event:YOZORA_MEDIA_ERROR value:2];
            return;
        }
        _mediaID = request->id;
        _player = [[AVPlayer alloc] initWithURL:local];
        [self logPlaybackStage:[NSString stringWithFormat:OblakoL(@"log-player-stream"),
            _mediaID, OblakoAudioModeTitle(_audioMode)]];
        return;
    }
    if (request->id != _mediaID || !_player)
        return;
    if (request->command == YOZORA_MEDIA_CLOSE) {
        [self clearPlayer];
    } else if (request->command == YOZORA_MEDIA_PLAY) {
        [self logPlaybackStage:[NSString stringWithFormat:OblakoL(@"log-widget-play"), _mediaID]];
        [self cancelSource];
        _approved = YES;
        [self resume];
    }
}

- (void)resume
{
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *error = nil;
    if (![session setCategory:AVAudioSessionCategoryPlayback error:&error] ||
        ![session setActive:YES error:&error]) {
        OblakoNetworkLog([NSString stringWithFormat:OblakoL(@"log-audio-session-code"), (long)[error code]]);
        [self fail:@"audio-output-failed"];
        return;
    }
    OblakoNetworkLog(OblakoL(@"log-audio-session-active"));
    if (!_remoteControlsRegistered) {
        [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
        _remoteControlsRegistered = YES;
    }
    if ([self isViewLoaded] && self.view.window)
        [self becomeFirstResponder];
    _wantsPlayback = YES;
    _interrupted = NO;
    CFTimeInterval now = CACurrentMediaTime();
    _bufferDeadline = now + 25;
    _lastAdvance = 0;
    _lastResume = now;
    _samplePosition = Seconds(_player.currentTime);
    [_player play];
    [self publishNowPlaying];
    [self refresh];
}

- (void)updatePlayback:(NSTimer *)timer
{
    (void)timer;
    AVPlayerItem *item = _player.currentItem;
    if (item) {
        NSInteger status = (NSInteger)item.status;
        NSInteger buffer = ([item isPlaybackBufferEmpty] ? 1 : 0) |
            ([item isPlaybackLikelyToKeepUp] ? 2 : 0) | ([item isPlaybackBufferFull] ? 4 : 0);
        if (status != _lastItemStatus || buffer != _lastBufferState) {
            _lastItemStatus = status;
            _lastBufferState = buffer;
            OblakoNetworkLog([NSString stringWithFormat:OblakoL(@"log-player-buffer"),
                (long)status, !!(buffer & 1), !!(buffer & 2), !!(buffer & 4),
                (unsigned long)[[item loadedTimeRanges] count], Seconds(item.duration)]);
        }
    }
    if (item.status == AVPlayerItemStatusFailed || _player.status == AVPlayerStatusFailed) {
        NSError *error = item.error ? item.error : _player.error;
        OblakoNetworkLog([NSString stringWithFormat:OblakoL(@"log-player-error-code"), (long)[error code]]);
        if (!_approved && _source) {
            [_source reportMedia:_mediaID event:YOZORA_MEDIA_ERROR value:3];
            [self clearPlayer];  // The widget may choose another source for this same track.
        } else {
            if (![self retryStartup])
                [self fail:@"playback-stream-error"];
            return;
        }
    } else if (_source && item.status == AVPlayerItemStatusReadyToPlay) {
        if (!_metadataSent) {
            _metadataSent = YES;
            [_source reportMedia:_mediaID event:YOZORA_MEDIA_DURATION value:Seconds(item.duration)];
            [_source reportMedia:_mediaID event:YOZORA_MEDIA_SIZE value:0];
        }
        if (!_bufferSent) {
            NSArray *ranges = item.loadedTimeRanges;
            double buffered = BufferedAudioAhead(ranges, item.currentTime);
            double startBuffer = _audioMode == OblakoAudioSpeed ? 0.25 : 0.5;
            // Legacy AVPlayer can report an empty buffer while a continuous range is already available.
            if ([item isPlaybackLikelyToKeepUp] || [item isPlaybackBufferFull] || buffered >= startBuffer ||
                (![item isPlaybackBufferEmpty] && [ranges count])) {
                _bufferSent = YES;
                [self logPlaybackStage:[NSString stringWithFormat:OblakoL(@"log-player-ready"), buffered]];
                [_source reportMedia:_mediaID event:YOZORA_MEDIA_READY value:1];
            }
        }
    }

    if (_wantsPlayback && item) {
        CFTimeInterval now = CACurrentMediaTime();
        double position = Seconds(_player.currentTime);
        double change = position - _samplePosition;
        _samplePosition = position;
        double duration = Seconds(item.duration);
        // Some legacy items stop at their reported end before the notification arrives.
        if (_approved && item.status == AVPlayerItemStatusReadyToPlay &&
            _player.rate == 0 && position > 0 && duration > 0 && position >= duration) {
            [self finishItem:item];
            return;
        }
        // A legacy AVPlayer item can report an empty buffer even while its playhead advances.
        if (_player.rate > 0 && change > 0.02) {
            _lastAdvance = now;
            _bufferDeadline = now + 25;
            if (!_loggedFirstAdvance) {
                _loggedFirstAdvance = YES;
                [self logPlaybackStage:OblakoL(@"log-first-progress")];
            }
        }
        if (_player.rate == 0 && now - _lastResume >= 2 &&
            ([item isPlaybackLikelyToKeepUp] || [item isPlaybackBufferFull])) {
            _lastResume = now;
            OblakoNetworkLog(OblakoL(@"log-restart-after-buffering"));
            [_player play];
        }
        if (now >= _bufferDeadline) {
            OblakoNetworkLog([NSString stringWithFormat:OblakoL(@"log-playback-timeout"),
                position, (double)_player.rate]);
            [self fail:@"playback-stalled"];
            return;
        }
    }
    BOOL playing = [self playing];
    if (playing != _wasPlaying) {
        _wasPlaying = playing;
        [self publishNowPlaying];
        if (playing)
            OblakoNetworkLog([NSString stringWithFormat:OblakoL(@"log-playhead-moving"), _samplePosition]);
        else if (_wantsPlayback)
            OblakoNetworkLog(OblakoL(@"log-playhead-stopped"));
    } else if (_approved && !_publishedDuration && Seconds(item.duration) > 0) {
        [self publishNowPlaying];
    }
    [self updateTimedComments];
    [self refresh];
}

- (BOOL)playing
{
    return _wantsPlayback && _player.rate > 0 && _lastAdvance > 0 &&
        CACurrentMediaTime() - _lastAdvance < 2;
}

- (NSString *)currentArtist
{
    NSDictionary *entry = [self entry];
    if ([entry objectForKey:@"offlineFile"])
        return OblakoL(@"local-file");
    id artist = [entry objectForKey:@"artist"];
    if ([artist isKindOfClass:[NSString class]] && [artist length])
        return artist;
    return _resolvedArtist ?: OblakoArtistForTrack(entry);
}

- (void)publishNowPlaying
{
    if (!_approved || !_player)
        return;
    NSDictionary *entry = [self entry];
    NSString *title = [entry objectForKey:@"title"];
    NSString *artist = [self currentArtist];
    _publishedDuration = Seconds(_player.currentItem.duration);
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:@{
        MPMediaItemPropertyTitle: [title length] ? title : @"SoundCloud",
        MPMediaItemPropertyArtist: artist,
        MPNowPlayingInfoPropertyElapsedPlaybackTime: @(Seconds(_player.currentTime)),
        MPNowPlayingInfoPropertyPlaybackRate: @([self playing] ? _player.rate : 0),
        MPNowPlayingInfoPropertyPlaybackQueueIndex: @(_cursor),
        MPNowPlayingInfoPropertyPlaybackQueueCount: @([_order count])
    }];
    if (_publishedDuration > 0)
        [info setObject:@(_publishedDuration) forKey:MPMediaItemPropertyPlaybackDuration];
    if (_nowPlayingArtwork)
        [info setObject:_nowPlayingArtwork forKey:MPMediaItemPropertyArtwork];
    [[MPNowPlayingInfoCenter defaultCenter] setNowPlayingInfo:info];
}

- (void)clearNowPlaying
{
    [[MPNowPlayingInfoCenter defaultCenter] setNowPlayingInfo:nil];
    if (_remoteControlsRegistered) {
        [[UIApplication sharedApplication] endReceivingRemoteControlEvents];
        _remoteControlsRegistered = NO;
        if ([self isFirstResponder])
            [self resignFirstResponder];
    }
}

- (void)handlePlaybackRemoteEvent:(UIEvent *)event
{
    if (event.type != UIEventTypeRemoteControl || !_approved || !_player)
        return;
    switch (event.subtype) {
    case UIEventSubtypeRemoteControlPlay:
        if (!_wantsPlayback)
            [self toggle];
        break;
    case UIEventSubtypeRemoteControlPause:
    case UIEventSubtypeRemoteControlStop:
        if (_wantsPlayback)
            [self toggle];
        break;
    case UIEventSubtypeRemoteControlTogglePlayPause:
        [self toggle];
        break;
    case UIEventSubtypeRemoteControlNextTrack:
        [self next];
        break;
    case UIEventSubtypeRemoteControlPreviousTrack:
        [self previous];
        break;
    default:
        break;
    }
}

- (void)refresh
{
    if (!_wantsPlayback)
        [self hideComment];
    if (![self isViewLoaded])
        return;
    NSDictionary *entry = [self entry];
    _trackTitle.text = entry ? [entry objectForKey:@"title"] : OblakoL(@"nothing-playing");
    _artist.text = entry ? [self currentArtist] : OblakoL(@"choose-track");
    _previous.enabled = [self neighbor:-1] != NSNotFound || (_approved && _player != nil);
    _next.enabled = [self neighbor:1] != NSNotFound;
    _toggle.enabled = entry != nil;
    _add.enabled = _share.enabled = entry && ![entry objectForKey:@"offlineFile"];
    BOOL commentsHidden = ![[NSUserDefaults standardUserDefaults] boolForKey:OblakoCommentsKey] || !_artworkTrack;
    if (_comments.hidden != commentsHidden) {
        _comments.hidden = commentsHidden;
        [self.view setNeedsLayout];
    }
    _shuffleButton.enabled = [_order count] > 1;
    _shuffleButton.selected = _shuffle;
    _shuffleButton.accessibilityValue = _shuffle ? OblakoL(@"enabled") : OblakoL(@"disabled");
    _repeatButton.enabled = entry != nil;
    _repeatButton.selected = _repeat != OblakoRepeatOff;
    NSString *repeatTitle = _repeat == OblakoRepeatOne ? OblakoL(@"repeat-one") :
        (_repeat == OblakoRepeatAll ? OblakoL(@"repeat-all") : OblakoL(@"repeat"));
    [_repeatButton setTitle:repeatTitle forState:UIControlStateNormal];
    _repeatButton.accessibilityValue = _repeat == OblakoRepeatOne ? OblakoL(@"one-track") :
        (_repeat == OblakoRepeatAll ? OblakoL(@"whole-queue") : OblakoL(@"repeat-off"));
    BOOL preparing = _source || (_wantsPlayback && ![self playing]);
    BOOL canPause = _source || _wantsPlayback;
    _toggle.selected = canPause;
    _toggle.accessibilityLabel = _source ? OblakoL(@"cancel-loading") : (canPause ? OblakoL(@"pause") : OblakoL(@"play"));
    if (preparing)
        [_activity startAnimating];
    else
        [_activity stopAnimating];
    double duration = _approved ? Seconds(_player.currentItem.duration) : 0;
    double position = _approved ? Seconds(_player.currentTime) : 0;
    _slider.enabled = duration > 0;
    _slider.maximumValue = duration > 0 ? (float)duration : 1;
    if (!_slider.tracking)
        _slider.value = (float)position;
    _position.text = Clock(position);
    _duration.text = duration > 0 ? Clock(duration) : @"—";
    NSString *state = OblakoL(_message);
    if (!state && _source)
        state = OblakoL(@"connecting-track");
    else if (!state && preparing)
        state = OblakoL(@"loading-audio");
    else if (!state && _ended)
        state = OblakoL(@"track-ended");
    else if (!state && _approved && !_wantsPlayback)
        state = OblakoL(@"pause");
    _status.text = state;
}

- (void)toggle
{
    OblakoNetworkLog(_source ? OblakoL(@"log-cancel-startup") : (_wantsPlayback ? OblakoL(@"log-paused") : OblakoL(@"log-play-tapped")));
    if (_source) {
        [self cancelSource];
        [self clearPlayer];
        [self stopClock];
        [self clearNowPlaying];
        [self refresh];
    } else if (!_approved || !_player || _ended) {
        [self startTrack];
    } else if (_wantsPlayback) {
        _wantsPlayback = NO;
        [_player pause];
        [self publishNowPlaying];
        [self refresh];
    } else {
        [self resume];
    }
}

- (void)seek
{
    if (!_slider.enabled)
        return;
    [self seekToPosition:_slider.value];
}

- (void)seekToPosition:(double)position
{
    OblakoNetworkLog([NSString stringWithFormat:OblakoL(@"log-seek"), position]);
    _ended = NO;
    _bufferDeadline = CACurrentMediaTime() + 25;
    _lastAdvance = 0;
    _samplePosition = position;
    [self hideComment];
    _commentSeeking = YES;
    NSUInteger generation = ++_seekGeneration;
    [_player seekToTime:CMTimeMakeWithSeconds(position, 600) completionHandler:^(BOOL finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != _seekGeneration)
                return;
            _commentPosition = Seconds(_player.currentTime);
            _commentSeeking = NO;
            if (finished)
                [self publishNowPlaying];
        });
    }];
}

- (BOOL)seekToComment:(double)position
{
    AVPlayerItem *item = _player.currentItem;
    if (!_approved || item.status != AVPlayerItemStatusReadyToPlay)
        return NO;
    double duration = Seconds(item.duration);
    if (duration > position) {
        [self seekToPosition:position];
        return YES;
    }
    CMTime time = CMTimeMakeWithSeconds(position, 600);
    for (NSValue *value in item.seekableTimeRanges) {
        if (CMTimeRangeContainsTime([value CMTimeRangeValue], time)) {
            [self seekToPosition:position];
            return YES;
        }
    }
    return NO;
}

- (void)prepareCommentsForTrack:(NSURL *)track
{
    if (![[NSUserDefaults standardUserDefaults] boolForKey:OblakoCommentsKey])
        track = nil;
    if ((!track && !_commentPage) || [track isEqual:_commentPage.track])
        return;
    [_commentPage release];
    _commentPage = track ? [[OblakoCommentPage alloc] initWithTrack:track] : nil;
    _automaticCommentsRequested = NO;
    [self hideComment];
}

- (void)hideComment
{
    if (!_visibleComment)
        return;
    _commentCard.hidden = YES;
    _commentCard.accessibilityLabel = nil;
    _commentAuthor.text = nil;
    _commentBody.text = nil;
    [_visibleComment release];
    _visibleComment = nil;
    _commentExpires = 0;
}

- (void)updateCommentText
{
    _commentAuthor.text = [_visibleComment objectForKey:@"author"] ?: OblakoL(@"unknown-comment-author");
    _commentBody.text = [_visibleComment objectForKey:@"body"];
    _commentCard.accessibilityLabel = [NSString stringWithFormat:@"%@. %@", _commentAuthor.text, _commentBody.text];
}

- (void)requestTimedComments
{
    if (_commentPage && !_automaticCommentsRequested) {
        _automaticCommentsRequested = YES;
        [_commentPage load];
    }
}

- (void)updateTimedComments
{
    if (!_approved)
        return;

    [self prepareCommentsForTrack:_artworkTrack];
    [self requestTimedComments];

    // Advance the baseline during seeks, while paused, and while the player is offscreen.
    double previous = _commentPosition;
    double position = Seconds(_player.currentTime);
    if (position || previous >= 0)
        _commentPosition = position;
    CFTimeInterval now = CACurrentMediaTime();
    if (!_commentPage || !_playerVisible || _commentSeeking || _slider.tracking ||
        !_wantsPlayback || _player.rate <= 0 ||
        [UIApplication sharedApplication].applicationState != UIApplicationStateActive ||
        position < MAX(0, previous) || position - previous > 1) {
        [self hideComment];
        return;
    }
    if (_visibleComment && now >= _commentExpires)
        [self hideComment];
    // Give each card time to be read. Comments crossed while it is visible are consumed.
    if (_visibleComment || position <= MAX(0, previous))
        return;

    NSDictionary *matched = nil;
    double latest = previous;
    for (NSDictionary *row in _commentPage.rows) {
        NSNumber *time = [row objectForKey:@"time"];
        double seconds = [time doubleValue] / 1000;
        if (time && seconds > latest && seconds <= position) {
            matched = row;
            latest = seconds;
        }
    }
    if (matched) {
        _visibleComment = [matched retain];
        _commentExpires = now + 3.2;
        [self updateCommentText];
        _commentCard.hidden = NO;
    }
}

- (void)showComments
{
    NSURL *track = TrackURL([self entry]);
    [self prepareCommentsForTrack:track];
    if (!_commentPage)
        return;
    UIViewController *comments = OblakoComments(_commentPage, ^BOOL(double seconds) {
        return [track isEqual:TrackURL([self entry])] && [self seekToComment:seconds];
    });
    [self.navigationController pushViewController:comments animated:YES];
}

- (void)toggleShuffle
{
    NSUInteger current = [self trackIndex];
    if (current == NSNotFound || [_tracks count] < 2)
        return;
    _shuffle = !_shuffle;
    [[NSUserDefaults standardUserDefaults] setBool:_shuffle forKey:ShuffleKey];
    [self orderStartingAt:current];
    [self refresh];
}

- (void)cycleRepeat
{
    _repeat = (OblakoRepeat)((_repeat + 1) % 3);
    [[NSUserDefaults standardUserDefaults] setInteger:_repeat forKey:RepeatKey];
    [self refresh];
}

- (void)previous
{
    OblakoNetworkLog(OblakoL(@"log-previous-track"));
    NSUInteger previous = [self neighbor:-1];
    if (previous != NSNotFound) {
        _cursor = previous;
        [self startTrack];
    } else if (_approved && _player) {
        [self seekToPosition:0];
        [self refresh];
    }
}

- (void)next
{
    OblakoNetworkLog(OblakoL(@"log-next-track"));
    NSUInteger next = [self neighbor:1];
    if (next != NSNotFound) {
        _cursor = next;
        [self startTrack];
    }
}

- (void)ended:(NSNotification *)note
{
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:_cmd withObject:note waitUntilDone:NO];
        return;
    }
    [self finishItem:note.object];
}

- (void)finishItem:(AVPlayerItem *)item
{
    if (!item || item != _player.currentItem || !_approved || !_wantsPlayback)
        return;
    _wantsPlayback = NO;
    _ended = YES;
    if (_repeat == OblakoRepeatOne || (_repeat == OblakoRepeatAll && [_order count] == 1)) {
        // A proxied stream may no longer be seekable after its final segment.
        OblakoNetworkLog(OblakoL(@"log-repeat-track"));
        [self startTrack];
        return;
    }
    NSUInteger next = [self neighbor:1];
    if (next != NSNotFound) {
        OblakoNetworkLog(next == 0 ? OblakoL(@"log-repeat-queue") : OblakoL(@"log-queue-advance"));
        _cursor = next;
        [self startTrack];
        return;
    }
    [self publishNowPlaying];
    [self refresh];
}

- (void)failedToFinish:(NSNotification *)note
{
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:_cmd withObject:note waitUntilDone:NO];
        return;
    }
    if (note.object == _player.currentItem && ![self retryStartup])
        [self fail:@"playback-interrupted"];
}

- (void)interrupted:(NSNotification *)note
{
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:_cmd withObject:note waitUntilDone:NO];
        return;
    }
    // iOS 5 has AVAudioSession but may not send the newer interruption notification.
    if (!_approved)
        return;
    if ([[note.userInfo objectForKey:@"AVAudioSessionInterruptionTypeKey"] unsignedIntegerValue] == 1) {
        _interrupted = _wantsPlayback;
        _wantsPlayback = NO;
        [_player pause];
        [self publishNowPlaying];
        [self refresh];
    } else if (_interrupted) {
        _interrupted = NO;
        if ([[note.userInfo objectForKey:@"AVAudioSessionInterruptionOptionKey"] unsignedIntegerValue] & 1)
            [self resume];
    }
}

- (void)addToPlaylist
{
    OblakoNetworkLog(OblakoL(@"log-add-to-playlist"));
    NSDictionary *entry = [self entry];
    OblakoChoosePlaylist(self, TrackURL(entry), [entry objectForKey:@"title"], [entry objectForKey:@"artist"]);
}

- (void)shareTrack
{
    OblakoNetworkLog(OblakoL(@"log-share"));
    OblakoShareTrack(self, TrackURL([self entry]));
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self cancelSource];
    [self clearPlayer];
    [self stopClock];
    [_tracks release];
    [_order release];
    [_message release];
    [_artworkTrack release];
    [_artworkOperation cancel];
    [_artworkOperation release];
    [_artwork release];
    [_nowPlayingArtwork release];
    [_resolvedArtist release];
    [_commentPage release];
    [super dealloc];
}
@end

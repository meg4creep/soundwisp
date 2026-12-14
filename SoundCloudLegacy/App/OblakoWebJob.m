// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoWebJob.h"
#import "OblakoLibrary.h"
#import "OblakoNetwork.h"
#import <QuartzCore/QuartzCore.h>
#include <string.h>

static dispatch_queue_t WebQueue(void)
{
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("soundwisp.web", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

static NSString *const WidgetPage = @"https://soundwisp.invalid/player/";
static NSString *const OrderedWidgetPage = @"https://soundwisp.invalid/player/retry/";

typedef enum {
    WidgetParallel,
    WidgetOrdered,
    WidgetDirect
} WidgetAttempt;

static BOOL IsAudioSource(const yozora_media_request *request)
{
    if (request->video)
        return NO;
    NSURL *url = [NSURL URLWithString:[NSString stringWithUTF8String:request->url]];
    NSString *host = [[url host] lowercaseString];
    return [[url scheme] isEqualToString:@"https"] && ![url user] && ![url password] && ![url port] &&
        ([host hasSuffix:@".sndcdn.com"] || [host hasSuffix:@".soundcloud.cloud"]);
}

@implementation OblakoWebJob {
    NSURL *_url;
    NSURL *_track;
    id<OblakoWebJobDelegate> _delegate;  // main thread
    BOOL _started;
    BOOL _hadMedia, _sawMedia, _sawWidget;
    WidgetAttempt _attempt;
    int _widgetStatus;
    unsigned _jobID;
    unsigned _activeMediaID;
    CFTimeInterval _startedAt, _lastProgressLog;
    yozora_load_state _lastLoadState;
    yozora_core *_core;                 // WebQueue
    CFTimeInterval _deadline, _retryPlayAt;
}
@synthesize jobID = _jobID;

- (id)initWithTrackURL:(NSURL *)track delegate:(id<OblakoWebJobDelegate>)delegate
{
    self = [super init];
    if (self) {
        _track = [OblakoPublicTrackURL(track) copy];
        _url = [OblakoPlayerURL(_track) copy];
        _delegate = delegate;
    }
    return self;
}

- (void)log:(NSString *)message
{
    OblakoNetworkLog([NSString stringWithFormat:@"Трек #%u · +%.0f мс · %@",
        _jobID, (CACurrentMediaTime() - _startedAt) * 1000, message]);
}

- (void)closeCore
{
    if (_core) {
        yozora_core_destroy(_core);
        _core = NULL;
    }
}

- (void)cancel
{
    _delegate = nil;
    dispatch_async(WebQueue(), ^{ [self closeCore]; });
}

- (void)fail:(NSString *)message
{
    [self log:message];
    [self closeCore];
    dispatch_async(dispatch_get_main_queue(), ^{
        [_delegate webJob:self failed:message];
    });
}

- (BOOL)retryWidgetAt:(CFTimeInterval)now
{
    if (_attempt != WidgetParallel)
        return NO;
    // READY alone does not mean the widget started loading audio. Try a fresh iframe
    // with an explicit play command unless api.js failed or an audio source arrived.
    _attempt = !_sawMedia && _widgetStatus != 4 ? WidgetOrdered : WidgetDirect;
    _sawWidget = _sawMedia = NO;
    _activeMediaID = 0;
    _widgetStatus = 0;
    _retryPlayAt = 0;
    _deadline = now + 15;
    [self log:_attempt == WidgetOrdered ? @"запасная попытка · Widget API, play после READY" :
        @"запасная попытка · прямая страница виджета"];
    dispatch_async(dispatch_get_main_queue(), ^{
        [_delegate webJobWillRetry:self];
    });
    char error[256] = {0};
    return _attempt == WidgetOrdered ? [self loadWidgetWrapper] :
        yozora_core_load(_core, [[_url absoluteString] UTF8String], error, sizeof(error)) != 0;
}

- (void)poll
{
    if (!_core)
        return;
    CFTimeInterval now = CACurrentMediaTime();
    yozora_load_state state = yozora_core_state(_core);
    if (state != _lastLoadState || (state == YOZORA_LOAD_LOADING && now - _lastProgressLog >= 4)) {
        _lastProgressLog = now;
        _lastLoadState = state;
        [self log:[NSString stringWithFormat:@"документ · состояние %d · загрузка %.0f%% · пауза движка %lld мс",
            (int)state, yozora_core_progress(_core) * 100.0, yozora_core_stalled_ms()]];
    }
    if (state == YOZORA_LOAD_FAILED) {
        [self log:[NSString stringWithFormat:@"ошибка страницы %d", (int)yozora_core_page_error(_core)]];
        if (![self retryWidgetAt:now]) {
            [self fail:@"Не удалось открыть источник SoundCloud."];
            return;
        }
        [self schedulePoll];
        return;
    }

    const char *current = yozora_core_url(_core);
    NSURL *visible = current && *current ? [NSURL URLWithString:[NSString stringWithUTF8String:current]] : nil;
    yozora_media_request request;
    BOOL direct = _attempt == WidgetDirect;
    NSString *wrapper = _attempt == WidgetOrdered ? OrderedWidgetPage : WidgetPage;
    BOOL widget = direct ? [OblakoWidgetTrackURL(visible) isEqual:_track] :
        [[visible absoluteString] isEqualToString:wrapper];
    if (widget && !direct) {
        const char *title = yozora_core_title(_core);
        int status = title && strcmp(title, "sc-ready") == 0 ? 1 :
            (title && strcmp(title, "sc-error") == 0 ? 2 :
             (title && strcmp(title, "sc-bound") == 0 ? 3 :
              (title && strcmp(title, "sc-api-missing") == 0 ? 4 : 0)));
        if (status && _widgetStatus != status) {
            _widgetStatus = status;
            switch (status) {
            case 1:
                [self log:@"Widget API прислал READY, отправлена команда play"];
                if (!_sawMedia) {
                    // The device log shows valid OPENs within about two seconds of READY.
                    _retryPlayAt = now + 3.5;
                    _deadline = now + 8;
                }
                break;
            case 2:
                [self log:@"Widget API прислал ERROR"];
                break;
            case 3:
                [self log:@"Widget API загружен, обработчики установлены"];
                break;
            case 4:
                [self log:@"Widget API не загрузился"];
                if (_attempt == WidgetOrdered)
                    _deadline = now;
                break;
            }
        }
    }
    if (widget && state == YOZORA_LOAD_COMPLETE && !_sawWidget) {
        _sawWidget = YES;
        OblakoNetworkLog(@"Трек · контейнер виджета загружен");
    }
    while (yozora_core_take_media(_core, &request)) {
        if (request.command == YOZORA_MEDIA_OPEN || request.command == YOZORA_MEDIA_PLAY ||
            request.command == YOZORA_MEDIA_CLOSE)
            [self log:[NSString stringWithFormat:@"медиа-команда %d · элемент %u · видео %d · принят контекст %d",
                (int)request.command, request.id, request.video, widget]];
        if (!widget)
            continue;
        if (request.command == YOZORA_MEDIA_OPEN) {
            if (!IsAudioSource(&request)) {
                [self log:request.video ? @"виджет запросил видео" : @"источник не является HTTPS-аудио с CDN SoundCloud"];
                yozora_core_media_event(_core, request.id, YOZORA_MEDIA_ERROR, 4, 0);
                continue;
            }
            _activeMediaID = request.id;
            if (!_sawMedia) {
                _deadline = now + 22;
                _hadMedia = _sawMedia = YES;
                [self log:@"виджет предложил первый HTTPS-источник"];
            } else
                _deadline = MAX(_deadline, now + 4);
        } else if (request.id == _activeMediaID) {
            if (request.command == YOZORA_MEDIA_CLOSE)
                _activeMediaID = 0;
            else if (request.command == YOZORA_MEDIA_PLAY)
                _deadline = MAX(_deadline, now + 4); // Let the main thread consume the queued PLAY.
        }
        NSData *packet = [NSData dataWithBytes:&request length:sizeof(request)];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_delegate webJob:self mediaRequest:[packet bytes]];
        });
    }

    if (!direct && _widgetStatus == 2 && !_sawMedia) {
        [self fail:@"Виджет SoundCloud сообщил об ошибке трека."];
        return;
    }
    if (widget && _widgetStatus == 1 && !direct && !_sawMedia &&
        _retryPlayAt && now >= _retryPlayAt && now < _deadline) {
        _retryPlayAt = 0;
        // The script runs in an isolated world. The wrapper receives the request through the DOM.
        char *result = yozora_core_run_script(_core,
            "document.dispatchEvent(new Event('soundwisp-retry-play',{cancelable:true}))?'ignored':'sent'");
        [self log:result && strcmp(result, "sent") == 0 ?
            @"Widget API · повтор команды play после READY без OPEN" : @"Widget API · повтор команды play не отправлен"];
        free(result);
    }
    if (now >= _deadline) {
        if (_attempt == WidgetParallel) {
            if (![self retryWidgetAt:now]) {
                [self fail:@"Не удалось открыть виджет SoundCloud."];
                return;
            }
        } else {
            [self fail:_hadMedia ? @"SoundCloud не запустил этот поток." :
                @"Виджет SoundCloud не выдал поток для трека."];
            return;
        }
    }
    [self schedulePoll];
}

- (void)schedulePoll
{
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), WebQueue(), ^{
        @autoreleasepool { [self poll]; }
    });
}

- (BOOL)loadWidgetWrapper
{
    BOOL ordered = _attempt == WidgetOrdered;
    NSString *address = [_url absoluteString];
    if (ordered)
        address = [address stringByReplacingOccurrencesOfString:@"auto_play=true" withString:@"auto_play=false"];
    address = [address stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    // The usual path overlaps the official iframe and api.js requests.
    NSString *html = [NSString stringWithFormat:
        @"<!doctype html><meta name='viewport' content='width=device-width'>"
         "<iframe id='player' width='100%%' height='166' allow='autoplay' %@='%@'></iframe>"
         "<script src='https://w.soundcloud.com/player/api.js'></script>"
         "<script>(function(){"
         "if(!window.SC || !SC.Widget){document.title='sc-api-missing';return;}"
         "var frame=document.getElementById('player');"
         "if(frame.hasAttribute('data-player-src'))frame.src=frame.getAttribute('data-player-src');"
         "var w=SC.Widget(frame);"
         "var ready=false;"
         "document.title='sc-bound';"
         "w.bind(SC.Widget.Events.ERROR,function(){ready=false;document.title='sc-error';});"
         "w.bind(SC.Widget.Events.READY,function(){ready=true;document.title='sc-ready';w.play();});"
         "document.addEventListener('soundwisp-retry-play',function(event){"
         "if(ready){w.play();event.preventDefault();}});"
         "})();</script>", ordered ? @"data-player-src" : @"src", address];
    return yozora_core_load_html(_core, [html UTF8String], [html lengthOfBytesUsingEncoding:NSUTF8StringEncoding],
        [(ordered ? OrderedWidgetPage : WidgetPage) UTF8String]) != 0;
}

- (void)startAt:(CFTimeInterval)selectedAt
{
    if (_started)
        return;
    _started = YES;
    static unsigned nextJobID;
    _jobID = ++nextJobID;
    _startedAt = selectedAt;
    [self log:@"начало · официальный iframe · Media Source выключен"];
    OblakoLogMemory(@"до запуска трека");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 52), dispatch_get_main_queue(), ^{
        if (_delegate) {
            [self log:[NSString stringWithFormat:@"общий тайм-аут · пауза движка %lld мс", yozora_core_stalled_ms()]];
            [_delegate webJob:self failed:@"Истекло время запуска трека."];
        }
    });
    NSString *fonts = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"fonts"];
    NSString *roots = [[NSBundle mainBundle] pathForResource:@"ca-bundle" ofType:@"crt"];
    dispatch_async(WebQueue(), ^{
        @autoreleasepool {
            char error[256] = {0};
            _core = roots ? yozora_core_create([fonts fileSystemRepresentation],
                [roots fileSystemRepresentation], error, sizeof(error)) : NULL;
            if (!_core) {
                [self fail:@"Не удалось запустить подключение к SoundCloud."];
                return;
            }
            yozora_core_configure_soundwisp(_core, 0, 0);
            yozora_core_resize(_core, 360, 166, 1);
            if (![self loadWidgetWrapper]) {
                [self fail:@"Не удалось открыть адрес SoundCloud."];
                return;
            }
            _deadline = CACurrentMediaTime() + 18;
            [self poll];
        }
    });
}

- (void)reportMedia:(unsigned)media event:(yozora_media_event_kind)event value:(double)value
{
    dispatch_async(WebQueue(), ^{
        if (_core) {
            if (event == YOZORA_MEDIA_ERROR && media == _activeMediaID)
                _activeMediaID = 0;
            yozora_core_media_event(_core, media, event, value, 0);
        }
    });
}

- (void)dealloc
{
    [_url release];
    [_track release];
    [super dealloc];
}
@end

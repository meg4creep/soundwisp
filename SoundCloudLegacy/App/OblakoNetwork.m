// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoNetwork.h"
#import "OblakoPlaylists.h"
#import "OblakoPreferences.h"
#import <curl/curl.h>
#import <ImageIO/ImageIO.h>
#import <mach/mach.h>
#import <sys/sysctl.h>
#import <AVFoundation/AVFoundation.h>
#import <fcntl.h>
#import <unistd.h>
#import <math.h>
#import <errno.h>
#import <string.h>

static NSString *const LoggingKey = @"soundwisp.networkLogging";
static NSString *const NetworkLogChanged = @"soundwisp.networkLogChanged";
static NSMutableArray *NetworkEvents;
static const NSUInteger LogLimit = 500;

static NSString *LogPath(void)
{
    return [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) lastObject]
        stringByAppendingPathComponent:@"soundwisp-tester.log"];
}

static NSOperationQueue *LogQueue(void)
{
    static NSOperationQueue *queue;
    if (!queue) {
        queue = [[NSOperationQueue alloc] init];
        queue.maxConcurrentOperationCount = 1;
    }
    return queue;
}

static void LoadLog(void)
{
    if (NetworkEvents)
        return;
    NetworkEvents = [[NSMutableArray alloc] init];
    NSString *path = LogPath();
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    if ([attrs fileSize] > 256 * 1024)
        return;
    NSString *saved = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    for (NSString *line in [saved componentsSeparatedByString:@"\n"]) {
        if ([line length])
            [NetworkEvents addObject:line];
    }
    if ([NetworkEvents count] > LogLimit)
        [NetworkEvents removeObjectsInRange:NSMakeRange(0, [NetworkEvents count] - LogLimit)];
}

static NSString *DeviceSummary(void)
{
    char hardware[64] = {0};
    size_t size = sizeof(hardware) - 1;
    sysctlbyname("hw.machine", hardware, &size, NULL, 0);
    NSDictionary *bundle = [[NSBundle mainBundle] infoDictionary];
    return [NSString stringWithFormat:@"soundwisp %@ (%@) · armv7\niOS %@ · %s · ОЗУ %llu МБ",
        [bundle objectForKey:@"CFBundleShortVersionString"], [bundle objectForKey:@"CFBundleVersion"],
        [[UIDevice currentDevice] systemVersion], hardware,
        [[NSProcessInfo processInfo] physicalMemory] / (1024ULL * 1024ULL)];
}

BOOL OblakoLowMemoryDevice(void)
{
    unsigned long long bytes = [[NSProcessInfo processInfo] physicalMemory];
    return bytes > 0 && bytes <= 600ULL * 1024 * 1024;
}

void OblakoLogMemory(NSString *stage)
{
    if (![[NSUserDefaults standardUserDefaults] boolForKey:LoggingKey])
        return;
    task_basic_info_data_t info;
    mach_msg_type_number_t count = TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_BASIC_INFO, (task_info_t)&info, &count) == KERN_SUCCESS)
        OblakoNetworkLog([NSString stringWithFormat:@"Память · %@ · RSS %.1f МБ", stage,
            (double)info.resident_size / (1024.0 * 1024.0)]);
}

// Record only fixed operation names and numeric results.
void OblakoNetworkLog(NSString *event)
{
    if (![[NSUserDefaults standardUserDefaults] boolForKey:LoggingKey])
        return;
    if (![NSThread isMainThread]) {
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{ OblakoNetworkLog(event); }];
        return;
    }
    LoadLog();
    BOOL compact = [NetworkEvents count] >= LogLimit;
    if (compact)
        [NetworkEvents removeObjectsInRange:NSMakeRange(0, 40)];
    static NSDateFormatter *clock;
    if (!clock) {
        clock = [[NSDateFormatter alloc] init];
        clock.locale = [[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"] autorelease];
        clock.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS Z";
    }
    NSString *line = [NSString stringWithFormat:@"%@  %@", [clock stringFromDate:[NSDate date]], event];
    [NetworkEvents addObject:line];
    NSString *lines = compact ? [NetworkEvents componentsJoinedByString:@"\n"] : line;
    NSData *data = [[lines stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    NSString *path = LogPath();
    [LogQueue() addOperationWithBlock:^{
        if (compact) {
            [data writeToFile:path atomically:YES];
            return;
        }
        int fd = open([path fileSystemRepresentation], O_CREAT | O_WRONLY | O_APPEND, 0600);
        if (fd < 0 && errno == ENOENT) {
            [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
                withIntermediateDirectories:YES attributes:nil error:NULL];
            fd = open([path fileSystemRepresentation], O_CREAT | O_WRONLY | O_APPEND, 0600);
        }
        if (fd >= 0) {
            const char *bytes = [data bytes];
            NSUInteger remaining = [data length];
            while (remaining) {
                ssize_t count = write(fd, bytes, remaining);
                if (count <= 0)
                    break;
                bytes += count;
                remaining -= (NSUInteger)count;
            }
            close(fd);
        }
    }];
    [[NSNotificationCenter defaultCenter] postNotificationName:NetworkLogChanged object:nil];
}

// Hostnames only. External addresses and local network names can carry user data.
static NSString *LogHost(const char *hostname)
{
    NSString *host = hostname ? [[NSString stringWithUTF8String:hostname] lowercaseString] : nil;
    for (NSString *domain in [NSArray arrayWithObjects:@"soundcloud.com", @"sndcdn.com", @"soundcloud.cloud", nil])
        if ([host isEqualToString:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]])
            return host;
    return host ? @"внешний сервер" : @"адрес не определён";
}

void oblako_web_http(const char *host, int status, int error)
{
    @autoreleasepool {
        if (![[NSUserDefaults standardUserDefaults] boolForKey:LoggingKey])
            return;
        OblakoNetworkLog([NSString stringWithFormat:@"WebKit · %@ · HTTP %d · ошибка %d",
            LogHost(host), status, error]);
    }
}

void oblako_stream_transfer(const char *host, int kind, long status, int curlCode, long tlsResult)
{
    @autoreleasepool {
        if (![[NSUserDefaults standardUserDefaults] boolForKey:LoggingKey])
            return;
        NSString *stage = kind == 2 ? @"конвертация HLS" : (kind == 1 ? @"плейлист HLS" : @"медиазапрос");
        OblakoNetworkLog([NSString stringWithFormat:@"Прокси · %@ · %@ · HTTP %ld · код %d · TLS %ld",
            LogHost(host), stage, status, curlCode, tlsResult]);
    }
}

typedef struct {
    NSMutableData *data;
    NSUInteger limit;
} PublicResponse;

static size_t CollectPublicResponse(char *bytes, size_t size, size_t count, void *context)
{
    PublicResponse *response = context;
    if (!size || count > (response->limit - [response->data length]) / size)
        return 0;
    [response->data appendBytes:bytes length:size * count];
    return size * count;
}

typedef enum {
    PublicDiagnostics,
    PublicDetails,
    PublicThumbnails,
    PublicQueueCount
} PublicRequestType;

static NSOperation *RequestPublicData(NSString *endpoint, NSString *label, BOOL head, NSUInteger limit,
    PublicRequestType type, void (^completion)(NSData *data))
{
    static NSOperationQueue *queues[PublicQueueCount];
    if (!queues[type]) {
        queues[type] = [[NSOperationQueue alloc] init];
        queues[type].maxConcurrentOperationCount = type == PublicDiagnostics ? 1 : 2;
    }
    NSString *roots = [[NSBundle mainBundle] pathForResource:@"ca-bundle" ofType:@"crt"];
    NSBlockOperation *operation = [NSBlockOperation blockOperationWithBlock:^{
        CURL *handle = roots ? curl_easy_init() : NULL;
        PublicResponse response = { [NSMutableData data], limit };
        CURLcode code = CURLE_FAILED_INIT;
        long status = 0;
        long tls = 0;
        double dns = 0, connect = 0, handshake = 0, firstByte = 0;
        NSTimeInterval started = [NSDate timeIntervalSinceReferenceDate];
        if (handle) {
            curl_easy_setopt(handle, CURLOPT_URL, [endpoint UTF8String]);
            curl_easy_setopt(handle, CURLOPT_PROTOCOLS_STR, "https");
            curl_easy_setopt(handle, CURLOPT_FOLLOWLOCATION, 0L);
            curl_easy_setopt(handle, CURLOPT_NOBODY, head ? 1L : 0L);
            curl_easy_setopt(handle, CURLOPT_NOSIGNAL, 1L);
            curl_easy_setopt(handle, CURLOPT_CONNECTTIMEOUT, 8L);
            curl_easy_setopt(handle, CURLOPT_TIMEOUT, 12L);
            curl_easy_setopt(handle, CURLOPT_CAINFO, [roots fileSystemRepresentation]);
            curl_easy_setopt(handle, CURLOPT_SSL_VERIFYPEER, 1L);
            curl_easy_setopt(handle, CURLOPT_SSL_VERIFYHOST, 2L);
            curl_easy_setopt(handle, CURLOPT_WRITEFUNCTION, CollectPublicResponse);
            curl_easy_setopt(handle, CURLOPT_WRITEDATA, &response);
            if (type != PublicDiagnostics)
                curl_easy_setopt(handle, CURLOPT_USERAGENT,
                    "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1");
            code = curl_easy_perform(handle);
            curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &status);
            curl_easy_getinfo(handle, CURLINFO_SSL_VERIFYRESULT, &tls);
            curl_easy_getinfo(handle, CURLINFO_NAMELOOKUP_TIME, &dns);
            curl_easy_getinfo(handle, CURLINFO_CONNECT_TIME, &connect);
            curl_easy_getinfo(handle, CURLINFO_APPCONNECT_TIME, &handshake);
            curl_easy_getinfo(handle, CURLINFO_STARTTRANSFER_TIME, &firstByte);
            curl_easy_cleanup(handle);
        }
        NSData *result = code == CURLE_OK && status == 200 ? response.data : nil;
        NSString *event = [NSString stringWithFormat:@"%@ · %@ · curl %d · HTTP %ld · TLS %ld · DNS %.0f / TCP %.0f / TLS %.0f / ответ %.0f мс · %.1f с",
            label, LogHost([[[NSURL URLWithString:endpoint] host] UTF8String]), (int)code, status, tls, dns * 1000, connect * 1000, handshake * 1000, firstByte * 1000,
            [NSDate timeIntervalSinceReferenceDate] - started];
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            OblakoNetworkLog(event);
            if (completion)
                completion(result);
        }];
    }];
    [queues[type] addOperation:operation];
    return operation;
}

static void ProbeURL(NSString *endpoint, NSString *label, BOOL head, void (^completion)(NSData *data))
{
    RequestPublicData(endpoint, label, head, 64 * 1024, PublicDiagnostics, completion);
}

NSOperation *OblakoFetchEmbed(NSString *encodedURL, void (^completion)(NSData *data))
{
    NSString *endpoint = [@"https://soundcloud.com/oembed?format=json&url=" stringByAppendingString:encodedURL];
    return RequestPublicData(endpoint, @"oEmbed", NO, 64 * 1024, PublicDetails, completion);
}

static NSOperation *FetchArtwork(NSURL *url, PublicRequestType type, NSUInteger limit, void (^completion)(NSData *data))
{
    NSString *host = [[url host] lowercaseString];
    NSString *extension = [[[url path] pathExtension] lowercaseString];
    if (![[url scheme] isEqualToString:@"https"] || ![host hasSuffix:@".sndcdn.com"] ||
        [url port] || [url user] || [url password] ||
        ![@[@"jpg", @"jpeg", @"png"] containsObject:extension]) {
        completion(nil);
        return nil;
    }
    return RequestPublicData([url absoluteString], type == PublicThumbnails ? @"Миниатюра" : @"Обложка",
        NO, limit, type, completion);
}

NSOperation *OblakoFetchArtworkData(NSURL *url, void (^completion)(NSData *data))
{
    return FetchArtwork(url, PublicDetails, 768 * 1024, completion);
}

NSOperation *OblakoFetchSearchThumbnail(NSURL *url, void (^completion)(NSData *data))
{
    return FetchArtwork(url, PublicThumbnails, 192 * 1024, completion);
}

CGImageRef OblakoCreateArtworkThumbnail(NSData *data, NSUInteger maxPixels)
{
    if (!data)
        return NULL;
    CGImageSourceRef source = CGImageSourceCreateWithData((CFDataRef)data, NULL);
    if (!source)
        return NULL;
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: (id)kCFBooleanTrue,
        (id)kCGImageSourceCreateThumbnailWithTransform: (id)kCFBooleanTrue,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(maxPixels)
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (CFDictionaryRef)options);
    CFRelease(source);
    return image;
}

void OblakoFetchCommentPage(NSURL *track, void (^completion)(NSData *data))
{
    track = OblakoPublicTrackURL(track);
    if (!track) {
        completion(nil);
        return;
    }
    NSString *endpoint = [@"https://m.soundcloud.com" stringByAppendingFormat:@"%@/comments", [track path]];
    RequestPublicData(endpoint, @"Комментарии · публичный HTML", NO, 512 * 1024, PublicDetails, completion);
}

static NSData *TestTone(void)
{
    const uint32_t samples = 8000, sampleRate = 16000, bytes = samples * 2;
    const uint32_t wave[] = {0x46464952, 36 + bytes, 0x45564157, 0x20746d66,
        16, 0x00010001, sampleRate, sampleRate * 2, 0x00100002, 0x61746164, bytes};
    NSMutableData *data = [NSMutableData dataWithLength:sizeof(wave) + bytes];
    memcpy([data mutableBytes], wave, sizeof(wave));
    int16_t *pcm = (int16_t *)((uint8_t *)[data mutableBytes] + sizeof(wave));
    for (uint32_t i = 0; i < samples; i++) {
        double ramp = MIN(1.0, MIN(i, samples - i - 1) / 160.0);
        pcm[i] = (int16_t)(sin(i * (440.0 * 6.28318530718 / sampleRate)) * 3000 * ramp);
    }
    return data;
}

@interface OblakoNetworkController : UIViewController <AVAudioPlayerDelegate> {
    UITextView *_log;
    UISegmentedControl *_tools;
    AVAudioPlayer *_tone;
    UIActivityIndicatorView *_checking;
    BOOL _reloadScheduled;
}
@property (nonatomic, assign) id<OblakoLibraryDelegate> browserDelegate;
@end

@implementation OblakoNetworkController
@synthesize browserDelegate = _browserDelegate;

- (void)loadView
{
    UIView *root = [[[UIView alloc] initWithFrame:[[UIScreen mainScreen] applicationFrame]] autorelease];
    root.backgroundColor = OblakoBackgroundColor();
    self.view = root;
    CGFloat width = root.bounds.size.width;
    CGFloat height = root.bounds.size.height;
    UISegmentedControl *tools = [[[UISegmentedControl alloc] initWithItems:
        [NSArray arrayWithObjects:@"Сеть", @"Звук", @"Трек", nil]] autorelease];
    _tools = tools;
    tools.frame = CGRectMake(8, 8, width - 16, 32);
    tools.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    tools.momentary = YES;
    tools.tintColor = OblakoSurfaceColor();
    [tools addTarget:self action:@selector(runTool:) forControlEvents:UIControlEventValueChanged];
    [tools setEnabled:self.browserDelegate != nil forSegmentAtIndex:2];
    [root addSubview:tools];
    _checking = [[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite] autorelease];
    _checking.frame = CGRectMake(width - 30, 52, 20, 20);
    _checking.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [root addSubview:_checking];
    UIButton *copy = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    copy.frame = CGRectMake(8, 46, (width - 24) / 2, 34);
    copy.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [copy setTitle:@"Скопировать журнал" forState:UIControlStateNormal];
    [copy addTarget:self action:@selector(copyLog) forControlEvents:UIControlEventTouchUpInside];
    [root addSubview:copy];
    UIButton *clear = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    clear.frame = CGRectMake(width / 2 + 4, 46, (width - 24) / 2, 34);
    clear.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleLeftMargin;
    [clear setTitle:@"Очистить журнал" forState:UIControlStateNormal];
    [clear addTarget:self action:@selector(clearLog) forControlEvents:UIControlEventTouchUpInside];
    [root addSubview:clear];
    [root bringSubviewToFront:_checking];
    _checking.frame = CGRectMake(width - 33, 14, 18, 18);
    _checking.userInteractionEnabled = NO;
    _log = [[[UITextView alloc] initWithFrame:CGRectMake(4, 88, width - 8, MAX((CGFloat)0, height - 92))] autorelease];
    _log.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _log.editable = NO;
    _log.backgroundColor = OblakoBackgroundColor();
    _log.textColor = OblakoTextColor();
    _log.font = [UIFont systemFontOfSize:12];
    [root addSubview:_log];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Диагностика";
    UISwitch *enabled = [[[UISwitch alloc] init] autorelease];
    enabled.accessibilityLabel = @"Сетевое логирование";
    enabled.on = [[NSUserDefaults standardUserDefaults] boolForKey:LoggingKey];
    [enabled addTarget:self action:@selector(setLogging:) forControlEvents:UIControlEventValueChanged];
    UIBarButtonItem *toggle = [[[UIBarButtonItem alloc] initWithCustomView:enabled] autorelease];
    self.navigationItem.rightBarButtonItem = toggle;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NetworkLogChanged object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(logDidChange:)
        name:NetworkLogChanged object:nil];
    [self reloadLog];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    self.view.backgroundColor = _log.backgroundColor = OblakoBackgroundColor();
    _log.textColor = OblakoTextColor();
    _tools.tintColor = OblakoLightTheme() ? OblakoAccentColor() : OblakoSurfaceColor();
    _checking.activityIndicatorViewStyle = OblakoLightTheme() ?
        UIActivityIndicatorViewStyleGray : UIActivityIndicatorViewStyleWhite;
    [self reloadLog];
}

- (void)viewDidUnload
{
    _log = nil;
    _tools = nil;
    _checking = nil;
    [super viewDidUnload];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [_tone stop];
}

- (void)runTool:(UISegmentedControl *)sender
{
    switch (sender.selectedSegmentIndex) {
    case 0:
        if (_checking.isAnimating)
            break;
        [_checking startAnimating];
        OblakoLogMemory(@"стенд: начало проверки");
        ProbeURL(@"https://soundcloud.com/", @"Проверка сайта", YES, nil);
        ProbeURL(@"https://w.soundcloud.com/player/", @"Проверка хоста виджета", YES, nil);
        OblakoFetchEmbed(@"https%3A%2F%2Fsoundcloud.com%2Fforss%2Fflickermood", ^(NSData *data) {
            id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
            OblakoNetworkLog([json isKindOfClass:[NSDictionary class]] ? @"oEmbed · JSON получен" : @"oEmbed · JSON недоступен");
            [_checking stopAnimating];
        });
        break;
    case 1:
        [self testTone];
        break;
    case 2:
        [self.browserDelegate openOblakoPlaylist:[NSArray arrayWithObject:[NSDictionary dictionaryWithObjectsAndKeys:
            @"https://soundcloud.com/forss/flickermood", @"url", @"Forss — Flickermood", @"title", nil]] atIndex:0];
        break;
    }
}

- (void)clearLog
{
    LoadLog();
    [NetworkEvents removeAllObjects];
    NSString *path = LogPath();
    [LogQueue() addOperationWithBlock:^{ [[NSFileManager defaultManager] removeItemAtPath:path error:NULL]; }];
    [self reloadLog];
}

- (void)testTone
{
    _tone.delegate = nil;
    [_tone stop];
    [_tone release];
    NSError *error = nil;
    _tone = [[AVAudioPlayer alloc] initWithData:TestTone() error:&error];
    _tone.delegate = self;
    BOOL started = [_tone play];
    OblakoNetworkLog([NSString stringWithFormat:@"Локальный звук · %@ · код %ld",
        started ? @"тон запущен" : @"звук не запустился", (long)[error code]]);
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)success
{
    if (player == _tone)
        OblakoNetworkLog(success ? @"Локальный звук · тон доиграл" : @"Локальный звук · воспроизведение прервано");
}

- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error
{
    if (player == _tone)
        OblakoNetworkLog([NSString stringWithFormat:@"Локальный звук · ошибка декодирования %ld", (long)[error code]]);
}

- (void)logDidChange:(NSNotification *)notification
{
    (void)notification;
    if (_log.window && !_reloadScheduled) {
        _reloadScheduled = YES;
        [self performSelector:@selector(reloadPendingLog) withObject:nil afterDelay:0.35];
    }
}

- (void)reloadPendingLog
{
    _reloadScheduled = NO;
    if (_log.window)
        [self reloadLog];
}

- (void)reloadLog
{
    LoadLog();
    NSString *entries = [NetworkEvents componentsJoinedByString:@"\n"];
    _log.text = [NSString stringWithFormat:@"%@\n\n%@", DeviceSummary(), [entries length] ? entries :
        @"Нажмите «Сеть», «Звук» или «Трек». Для записи обычных действий включите переключатель вверху."];
}

- (void)setLogging:(UISwitch *)sender
{
    [[NSUserDefaults standardUserDefaults] setBool:sender.on forKey:LoggingKey];
    [self reloadLog];
}

- (void)copyLog
{
    LoadLog();
    [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"%@\n\n%@",
        DeviceSummary(), [NetworkEvents componentsJoinedByString:@"\n"]];
    UIAlertView *notice = [[[UIAlertView alloc] initWithTitle:@"Журнал скопирован"
        message:nil delegate:nil cancelButtonTitle:@"ОК" otherButtonTitles:nil] autorelease];
    [notice show];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _tone.delegate = nil;
    [_tone stop];
    [_tone release];
    [super dealloc];
}

@end

UIViewController *OblakoNetworkSettings(void)
{
    return OblakoTester(nil);
}

UIViewController *OblakoTester(id<OblakoLibraryDelegate> delegate)
{
    OblakoNetworkController *controller = [[[OblakoNetworkController alloc] init] autorelease];
    controller.browserDelegate = delegate;
    return controller;
}

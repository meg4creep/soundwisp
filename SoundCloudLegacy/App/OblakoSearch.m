// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoSearch.h"
#import "OblakoSearchMarkup.h"
#import "OblakoLibrary.h"
#import "OblakoNetwork.h"
#import <QuartzCore/QuartzCore.h>
#include "yozora_core.h"
#include <curl/curl.h>
#include <string.h>

static NSString *const SearchOrigin = @"https://m.soundcloud.com";
static const NSUInteger SearchResultLimit = 100;
static const NSUInteger RenderedRowLimit = 120;
static const char *MobileAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1";

static NSString *SearchAddress(NSString *encodedQuery, OblakoSearchCategory category)
{
    NSArray *routes = @[@"", @"sounds", @"people", @"sets"];
    return [NSString stringWithFormat:@"%@/search/%@?q=%@", SearchOrigin, [routes objectAtIndex:category], encodedQuery];
}

typedef struct {
    NSMutableArray *entries;
    NSMutableSet *seen;
    OblakoSearchCategory category;
} SearchResults;

static NSURL *PublicCollectionURL(NSURL *url, OblakoSearchCategory category)
{
    if (category != OblakoSearchProfiles && category != OblakoSearchPlaylists)
        return nil;
    NSString *host = [[url host] lowercaseString];
    if (![[url scheme] isEqualToString:@"https"] || [url port] || [url user] || [url password] ||
        ![@[@"soundcloud.com", @"m.soundcloud.com", @"www.soundcloud.com"] containsObject:(host ?: @"")])
        return nil;
    NSArray *path = [[url path] pathComponents];
    if (category == OblakoSearchProfiles ? [path count] != 2 :
        ([path count] != 4 || ![[path objectAtIndex:2] isEqualToString:@"sets"]))
        return nil;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"] invertedSet];
    for (NSUInteger i = 1; i < [path count]; i++)
        if ([[path objectAtIndex:i] rangeOfCharacterFromSet:invalid].location != NSNotFound)
            return nil;
    NSString *address = [[path subarrayWithRange:NSMakeRange(1, [path count] - 1)] componentsJoinedByString:@"/"];
    return [NSURL URLWithString:[@"https://soundcloud.com/" stringByAppendingString:address]];
}

static NSString *CollectionAddress(NSURL *url, OblakoSearchCategory category)
{
    NSString *path = [PublicCollectionURL(url, category) path];
    if (!path)
        return nil;
    return [NSString stringWithFormat:@"%@%@%@", SearchOrigin, path, category == OblakoSearchProfiles ? @"/tracks" : @""];
}

static NSString *ResultText(const char *text, NSUInteger limit)
{
    if (!text)
        return nil;
    NSString *value = [[NSString stringWithUTF8String:text]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([value length] > limit)
        value = [value substringWithRange:[value rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, limit)]];
    return [value length] ? value : nil;
}

static void AcceptResult(void *context, const char *address, const char *label, const char *subtitle, const char *artwork)
{
    SearchResults *results = context;
    if ([results->entries count] >= 30)
        return;
    NSString *href = [NSString stringWithUTF8String:address];
    NSString *title = ResultText(label, 180);
    if (![href length] || !title)
        return;
    if ([href hasPrefix:@"/"] && ![href hasPrefix:@"//"])
        href = [SearchOrigin stringByAppendingString:href];
    NSURL *candidate = [NSURL URLWithString:href];
    NSURL *url = results->category == OblakoSearchTracks ?
        OblakoPublicTrackURL(candidate) : PublicCollectionURL(candidate, results->category);
    if (!url || [results->seen containsObject:url])
        return;
    [results->seen addObject:url];
    NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        [url absoluteString], @"url", title, @"title", nil];
    NSString *detail = ResultText(subtitle, 140);
    if (detail)
        [entry setObject:detail forKey:results->category == OblakoSearchTracks ? @"artist" : @"subtitle"];
    if (artwork && strlen(artwork) <= 2048) {
        NSString *image = [NSString stringWithUTF8String:artwork];
        if (image)
            [entry setObject:image forKey:@"artwork"];
    }
    [results->entries addObject:entry];
}

static size_t CollectHTML(char *bytes, size_t size, size_t count, void *context)
{
    NSMutableData *data = context;
    const NSUInteger limit = 1024 * 1024;
    if (!size || count > (limit - [data length]) / size)
        return 0;
    [data appendBytes:bytes length:size * count];
    return size * count;
}

static int CancelTransfer(void *context, curl_off_t total, curl_off_t current, curl_off_t upload, curl_off_t sent)
{
    (void)total; (void)current; (void)upload; (void)sent;
    return [(NSOperation *)context isCancelled];
}

typedef void (^SearchCompletion)(NSOperation *, NSArray *, NSString *);

@interface OblakoSearchOperation : NSOperation
- (id)initWithAddress:(NSString *)address category:(OblakoSearchCategory)category
    collection:(BOOL)collection completion:(SearchCompletion)completion;
@end

@implementation OblakoSearchOperation {
    NSString *_url;
    OblakoSearchCategory _category;
    BOOL _collection;
    SearchCompletion _completion;
}

- (id)initWithAddress:(NSString *)address category:(OblakoSearchCategory)category
    collection:(BOOL)collection completion:(SearchCompletion)completion
{
    self = [super init];
    if (self) {
        _category = category;
        _url = [address copy];
        _collection = collection;
        _completion = [completion copy];
    }
    return self;
}

- (void)main
{
    @autoreleasepool {
        if ([self isCancelled])
            return;
        NSString *roots = [[NSBundle mainBundle] pathForResource:@"ca-bundle" ofType:@"crt"];
        CURL *handle = roots ? curl_easy_init() : NULL;
        NSMutableData *html = [NSMutableData data];
        long status = 0, tls = 0;
        double seconds = 0, firstByte = 0;
        CURLcode code = CURLE_FAILED_INIT;
        NSString *kind = _collection ? @"Список треков" : @"Поиск";
        OblakoNetworkLog([NSString stringWithFormat:@"%@ · GET m.soundcloud.com · публичный HTML", kind]);
        if (handle) {
            curl_easy_setopt(handle, CURLOPT_URL, [_url UTF8String]);
            curl_easy_setopt(handle, CURLOPT_PROTOCOLS_STR, "https");
            curl_easy_setopt(handle, CURLOPT_FOLLOWLOCATION, 0L);
            curl_easy_setopt(handle, CURLOPT_USE_SSL, (long)CURLUSESSL_ALL);
            curl_easy_setopt(handle, CURLOPT_SSL_VERIFYPEER, 1L);
            curl_easy_setopt(handle, CURLOPT_SSL_VERIFYHOST, 2L);
            curl_easy_setopt(handle, CURLOPT_CAINFO, [roots fileSystemRepresentation]);
            curl_easy_setopt(handle, CURLOPT_USERAGENT, MobileAgent);
            curl_easy_setopt(handle, CURLOPT_ACCEPT_ENCODING, "");
            curl_easy_setopt(handle, CURLOPT_NOSIGNAL, 1L);
            curl_easy_setopt(handle, CURLOPT_CONNECTTIMEOUT, 8L);
            curl_easy_setopt(handle, CURLOPT_TIMEOUT, 18L);
            curl_easy_setopt(handle, CURLOPT_WRITEFUNCTION, CollectHTML);
            curl_easy_setopt(handle, CURLOPT_WRITEDATA, html);
            curl_easy_setopt(handle, CURLOPT_NOPROGRESS, 0L);
            curl_easy_setopt(handle, CURLOPT_XFERINFOFUNCTION, CancelTransfer);
            curl_easy_setopt(handle, CURLOPT_XFERINFODATA, self);
            code = curl_easy_perform(handle);
            curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &status);
            curl_easy_getinfo(handle, CURLINFO_SSL_VERIFYRESULT, &tls);
            curl_easy_getinfo(handle, CURLINFO_TOTAL_TIME, &seconds);
            curl_easy_getinfo(handle, CURLINFO_STARTTRANSFER_TIME, &firstByte);
            curl_easy_cleanup(handle);
        }
        if ([self isCancelled]) {
            OblakoNetworkLog([NSString stringWithFormat:@"%@ · запрос отменён", kind]);
            return;
        }
        OblakoNetworkLog([NSString stringWithFormat:
            @"%@ · m.soundcloud.com · HTTP %ld · curl %d · TLS %ld · %lu байт · первый байт %.2f с · всего %.2f с",
            kind, status, (int)code, tls, (unsigned long)[html length], firstByte, seconds]);

        NSString *error = nil;
        SearchResults results = { [NSMutableArray array], [NSMutableSet set], _category };
        if (code != CURLE_OK || status != 200) {
            if (code == CURLE_OPERATION_TIMEDOUT)
                error = @"SoundCloud не ответил вовремя.";
            else if (status)
                error = [NSString stringWithFormat:@"Не удалось открыть страницу SoundCloud (HTTP %ld).", status];
            else
                error = @"Не удалось подключиться к SoundCloud.";
        } else {
            int cells = _collection ? OblakoReadCollectionMarkup([html bytes], [html length], AcceptResult, &results) :
                OblakoReadSearchMarkup([html bytes], [html length], _category, AcceptResult, &results);
            OblakoNetworkLog([NSString stringWithFormat:@"%@ · разбор HTML · категория %d · ячеек %d · принято %lu",
                kind, (int)_category, cells, (unsigned long)[results.entries count]]);
            if (cells < 0 || (cells > 0 && ![results.entries count]))
                error = _collection ? @"На публичной странице не удалось прочитать список треков." :
                    @"SoundCloud вернул страницу без распознаваемой выдачи.";
        }
        NSArray *entries = results.entries;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![self isCancelled])
                _completion(self, entries, error);
        });
    }
}

- (void)dealloc
{
    [_url release];
    [_completion release];
    [super dealloc];
}
@end

static NSOperation *FetchResults(NSString *address, OblakoSearchCategory category, BOOL collection,
                                 SearchCompletion completion)
{
    if (!address)
        return nil;
    static NSOperationQueue *queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = [[NSOperationQueue alloc] init];
        [queue setMaxConcurrentOperationCount:3];
    });
    NSOperation *operation = [[[OblakoSearchOperation alloc] initWithAddress:address
        category:category collection:collection completion:completion] autorelease];
    [queue addOperation:operation];
    return operation;
}

NSOperation *OblakoSearchResults(NSString *encodedQuery, OblakoSearchCategory category, SearchCompletion completion)
{
    if (category <= OblakoSearchAll || category >= OblakoSearchCategoryCount)
        return nil;
    return FetchResults(SearchAddress(encodedQuery, category), category, NO, completion);
}

NSOperation *OblakoCollectionTracks(NSURL *url, OblakoSearchCategory category, SearchCompletion completion)
{
    return FetchResults(CollectionAddress(url, category), OblakoSearchTracks, YES, completion);
}

static NSString *RenderedRowsScript(OblakoSearchCategory category, BOOL collection, NSUInteger offset)
{
    NSArray *panels = @[@"", @"Tracks", @"People", @"Playlists"];
    NSString *selector = collection ? @"main ul[class^=\"List_VerticalList__\"]" :
        [@"#search-results-tabs-panel-" stringByAppendingString:[panels objectAtIndex:category]];
    NSString *scope = collection ? @"document.querySelector('main')" : @"panel";
    return [NSString stringWithFormat:
        @"(function(){"
         "var panel=document.querySelector('%@');"
         "if(!panel)return '';"
         "var rows=panel.querySelectorAll('a[data-testid=\"cell-entity-link\"][href]');"
         "var spinner=%@.querySelector('[data-testid=\"loading-spinner\"]');"
         "var start=%lu, entries=[];"
         "if(spinner && rows.length && rows.length<=start){"
         "rows[rows.length-1].scrollIntoView(false);"
         "}"
         "for(var i=start;i<rows.length && i<start+10;i++){"
         "var row=rows[i], detail=row.querySelector('[class^=\"Information_CellSubtitle__\"]'),"
         "image=row.querySelector('img[data-testid=\"actual-image\"]');"
         "entries.push([row.getAttribute('href')||'',row.getAttribute('aria-label')||'',"
         "detail?detail.textContent:'',image?image.getAttribute('src')||'':'']);"
         "}"
         "return JSON.stringify([rows.length,!!spinner,document.readyState==='complete',entries]);"
         "})()", selector, scope, (unsigned long)offset];
}

typedef void (^SearchMoreCompletion)(NSOperation *, NSArray *, NSUInteger, BOOL, NSString *);

@interface OblakoSearchMoreOperation : NSOperation
- (id)initWithAddress:(NSString *)address category:(OblakoSearchCategory)category
    collection:(BOOL)collection offset:(NSUInteger)offset existing:(NSArray *)existing completion:(SearchMoreCompletion)completion;
@end

@implementation OblakoSearchMoreOperation {
    NSString *_url;
    OblakoSearchCategory _category;
    BOOL _collection;
    NSUInteger _offset;
    NSArray *_existing;
    SearchMoreCompletion _completion;
}

- (id)initWithAddress:(NSString *)address category:(OblakoSearchCategory)category
    collection:(BOOL)collection offset:(NSUInteger)offset existing:(NSArray *)existing completion:(SearchMoreCompletion)completion
{
    self = [super init];
    if (self) {
        _url = [address copy];
        _category = category;
        _collection = collection;
        _offset = offset;
        _existing = [existing copy];
        _completion = [completion copy];
    }
    return self;
}

- (void)main
{
    @autoreleasepool {
        if ([self isCancelled])
            return;
        NSString *fonts = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"fonts"];
        NSString *roots = [[NSBundle mainBundle] pathForResource:@"ca-bundle" ofType:@"crt"];
        char failure[256] = {0};
        yozora_core *core = roots ? yozora_core_create([fonts fileSystemRepresentation],
            [roots fileSystemRepresentation], failure, sizeof failure) : NULL;
        SearchResults results = { [NSMutableArray array], [NSMutableSet set], _category };
        for (NSDictionary *entry in _existing)
            [results.seen addObject:[NSURL URLWithString:[entry objectForKey:@"url"]]];
        BOOL hasMore = YES;
        if (core) {
            yozora_core_configure_soundwisp(core, 1, 0);
            yozora_core_resize(core, 390, 680, 1);
            if (yozora_core_load(core, [_url UTF8String], failure, sizeof failure))
                hasMore = [self collectFrom:core results:&results];
            yozora_core_destroy(core);
        }
        if ([self isCancelled])
            return;
        NSArray *entries = results.entries;
        NSUInteger nextOffset = _offset;
        NSString *error = hasMore && ![entries count] ? @"SoundCloud пока не показал новые результаты." : nil;
        OblakoNetworkLog([NSString stringWithFormat:@"%@ · продолжение в WebKit · категория %d · добавлено %lu",
            _collection ? @"Список треков" : @"Поиск", (int)_category, (unsigned long)[entries count]]);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![self isCancelled])
                _completion(self, entries, nextOffset, hasMore, error);
        });
    }
}

- (BOOL)collectFrom:(yozora_core *)core results:(SearchResults *)results
{
    CFTimeInterval deadline = CACurrentMediaTime() + 22;
    CFTimeInterval endObserved = 0;
    NSUInteger wanted = MIN((NSUInteger)10, SearchResultLimit - [_existing count]);
    while (![self isCancelled] && CACurrentMediaTime() < deadline) {
        @autoreleasepool {
            if (yozora_core_state(core) == YOZORA_LOAD_FAILED)
                break;
            const char *address = yozora_core_url(core);
            if (address && strcmp(address, [_url UTF8String]) == 0) {
                char *encoded = yozora_core_run_script(core, [RenderedRowsScript(_category, _collection, _offset) UTF8String]);
                size_t length = encoded ? strlen(encoded) : 0;
                NSData *json = length && length <= 128 * 1024 ? [NSData dataWithBytes:encoded length:length] : nil;
                free(encoded);
                id batch = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL] : nil;
                if ([batch isKindOfClass:[NSArray class]] && [batch count] == 4) {
                    for (NSArray *row in [batch objectAtIndex:3]) {
                        if ([results->entries count] >= wanted || _offset >= RenderedRowLimit)
                            break;
                        _offset++;
                        AcceptResult(results, [[row objectAtIndex:0] UTF8String], [[row objectAtIndex:1] UTF8String],
                            [[row objectAtIndex:2] UTF8String], [[row objectAtIndex:3] UTF8String]);
                    }
                    NSUInteger visible = [[batch objectAtIndex:0] unsignedIntegerValue];
                    BOOL atEnd = visible && _offset >= visible &&
                        [[batch objectAtIndex:2] boolValue] && ![[batch objectAtIndex:1] boolValue];
                    CFTimeInterval now = CACurrentMediaTime();
                    if (!atEnd)
                        endObserved = 0;
                    else if (!endObserved)
                        endObserved = now;
                    if ((endObserved && now - endObserved >= 1) || _offset >= RenderedRowLimit ||
                        [_existing count] + [results->entries count] >= SearchResultLimit)
                        return NO;
                    if ([results->entries count] >= wanted)
                        return !atEnd;
                }
            }
        }
        [NSThread sleepForTimeInterval:0.35];
    }
    return YES;
}

- (void)dealloc
{
    [_url release];
    [_existing release];
    [_completion release];
    [super dealloc];
}
@end

static NSOperation *FetchMore(NSString *address, OblakoSearchCategory category, BOOL collection,
                              NSUInteger offset, NSArray *existing, SearchMoreCompletion completion)
{
    if (!address || [existing count] >= SearchResultLimit || offset >= RenderedRowLimit)
        return nil;
    static NSOperationQueue *queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = [[NSOperationQueue alloc] init];
        queue.maxConcurrentOperationCount = 1;
    });
    NSOperation *operation = [[[OblakoSearchMoreOperation alloc] initWithAddress:address
        category:category collection:collection offset:offset existing:existing completion:completion] autorelease];
    [queue addOperation:operation];
    return operation;
}

NSOperation *OblakoSearchMore(NSString *encodedQuery, OblakoSearchCategory category,
    NSUInteger offset, NSArray *existing, SearchMoreCompletion completion)
{
    if (![encodedQuery length] || category <= OblakoSearchAll || category >= OblakoSearchCategoryCount)
        return nil;
    return FetchMore(SearchAddress(encodedQuery, category), category, NO, offset, existing, completion);
}

NSOperation *OblakoCollectionMore(NSURL *url, OblakoSearchCategory category, NSUInteger offset, NSArray *existing,
    SearchMoreCompletion completion)
{
    return FetchMore(CollectionAddress(url, category), OblakoSearchTracks, YES, offset, existing, completion);
}

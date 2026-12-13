// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoDownload.h"
#import "OblakoNetwork.h"
#import <AudioToolbox/AudioFile.h>
#include <curl/curl.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const unsigned long long MaxBytes = 100ULL * 1024 * 1024;

NSString *OblakoDownloadLinkError(NSURL *url)
{
    NSString *host = [[url host] lowercaseString];
    if (![[[url scheme] lowercaseString] isEqualToString:@"https"] || ![host length] ||
        [url user] || [url password] || ([url port] && [[url port] integerValue] != 443))
        return @"Нужна прямая HTTPS-ссылка на аудиофайл.";
    host = [host stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"."]];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyz0123456789-."] invertedSet];
    if (![host length] || [host rangeOfCharacterFromSet:invalid].location != NSNotFound)
        return @"Проверьте адрес аудиофайла.";
    for (NSString *domain in [NSArray arrayWithObjects:@"soundcloud.com", @"soundcloud.cloud",
         @"sndcdn.com", @"snd.sc", @"soundcloud.app.goo.gl", nil]) {
        if ([host isEqualToString:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]])
            return @"Эта загрузка принимает прямые ссылки от авторов. Потоки SoundCloud здесь не сохраняются.";
    }
    return nil;
}

@interface OblakoDownloadOperation : NSOperation
- (id)initWithURL:(NSURL *)url folder:(NSString *)folder
    progress:(void (^)(NSOperation *, unsigned long long, unsigned long long))progress
    completion:(void (^)(NSOperation *, NSString *))completion;
- (void)reportBytes:(unsigned long long)bytes total:(unsigned long long)total;
@end

typedef struct {
    FILE *file;
    OblakoDownloadOperation *operation;
    unsigned long long bytes;
    BOOL tooLarge;
} DownloadTransfer;

static size_t WriteAudio(char *data, size_t size, size_t count, void *context)
{
    DownloadTransfer *transfer = context;
    if (!size || !count || [transfer->operation isCancelled])
        return 0;
    if (count > (MaxBytes - transfer->bytes) / size) {
        transfer->tooLarge = YES;
        return 0;
    }
    size_t written = fwrite(data, 1, size * count, transfer->file);
    transfer->bytes += written;
    return written;
}

static int AudioProgress(void *context, curl_off_t total, curl_off_t now, curl_off_t sentTotal, curl_off_t sent)
{
    (void)sentTotal;
    (void)sent;
    DownloadTransfer *transfer = context;
    if ([transfer->operation isCancelled])
        return 1;
    if (total > (curl_off_t)MaxBytes) {
        transfer->tooLarge = YES;
        return 1;
    }
    if (now > 0)
        [transfer->operation reportBytes:(unsigned long long)now total:total > 0 ? (unsigned long long)total : 0];
    return 0;
}

static NSString *AudioExtension(NSString *path)
{
    AudioFileID file = NULL;
    NSURL *url = [NSURL fileURLWithPath:path];
    if (AudioFileOpenURL((CFURLRef)url, kAudioFileReadPermission, 0, &file) != noErr)
        return nil;
    AudioFileTypeID type = 0;
    UInt64 audioBytes = 0;
    UInt32 size = sizeof(type);
    OSStatus status = AudioFileGetProperty(file, kAudioFilePropertyFileFormat, &size, &type);
    size = sizeof(audioBytes);
    OSStatus readBytes = AudioFileGetProperty(file, kAudioFilePropertyAudioDataByteCount, &size, &audioBytes);
    AudioFileClose(file);
    if (status != noErr || readBytes != noErr || !audioBytes)
        return nil;
    switch (type) {
    case kAudioFileMP3Type: return @"mp3";
    case kAudioFileM4AType: return @"m4a";
    case kAudioFileAAC_ADTSType: return @"aac";
    case kAudioFileWAVEType: return @"wav";
    case kAudioFileAIFFType:
    case kAudioFileAIFCType: return @"aiff";
    default: return nil;
    }
}

static NSString *DestinationBase(NSURL *url)
{
    NSString *name = [[url lastPathComponent] stringByDeletingPathExtension];
    NSMutableCharacterSet *invalid = [[NSCharacterSet controlCharacterSet] mutableCopy];
    [invalid addCharactersInString:@"/\\:"];
    name = [[name componentsSeparatedByCharactersInSet:invalid] componentsJoinedByString:@" "];
    [invalid release];
    name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![name length] || [name hasPrefix:@"."])
        return @"Аудиофайл";
    if ([name length] > 45)
        name = [name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 45)]];
    return [[name dataUsingEncoding:NSUTF8StringEncoding] length] < 180 ? name : @"Аудиофайл";
}

@implementation OblakoDownloadOperation {
    NSURL *_url;
    NSString *_folder;
    void (^_progress)(NSOperation *, unsigned long long, unsigned long long);
    void (^_completion)(NSOperation *, NSString *);
    NSTimeInterval _lastProgress;
}

- (id)initWithURL:(NSURL *)url folder:(NSString *)folder
    progress:(void (^)(NSOperation *, unsigned long long, unsigned long long))progress
    completion:(void (^)(NSOperation *, NSString *))completion
{
    self = [super init];
    if (self) {
        _url = [url copy];
        _folder = [folder copy];
        _progress = [progress copy];
        _completion = [completion copy];
    }
    return self;
}

- (void)reportBytes:(unsigned long long)bytes total:(unsigned long long)total
{
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (!_progress || now - _lastProgress < 0.3)
        return;
    _lastProgress = now;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self isCancelled])
            _progress(self, bytes, total);
    });
}

- (NSString *)fetch:(FILE *)file
{
    NSString *roots = [[NSBundle mainBundle] pathForResource:@"ca-bundle" ofType:@"crt"];
    CURL *handle = roots ? curl_easy_init() : NULL;
    if (!handle)
        return @"Не удалось запустить защищённую загрузку.";

    DownloadTransfer transfer = { file, self, 0, NO };
    curl_easy_setopt(handle, CURLOPT_PROTOCOLS_STR, "https");
    curl_easy_setopt(handle, CURLOPT_FOLLOWLOCATION, 0L);
    curl_easy_setopt(handle, CURLOPT_SSL_VERIFYPEER, 1L);
    curl_easy_setopt(handle, CURLOPT_SSL_VERIFYHOST, 2L);
    curl_easy_setopt(handle, CURLOPT_CAINFO, [roots fileSystemRepresentation]);
    curl_easy_setopt(handle, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(handle, CURLOPT_CONNECTTIMEOUT, 12L);
    curl_easy_setopt(handle, CURLOPT_LOW_SPEED_LIMIT, 1L);
    curl_easy_setopt(handle, CURLOPT_LOW_SPEED_TIME, 30L);
    curl_easy_setopt(handle, CURLOPT_TIMEOUT, 600L);
    curl_easy_setopt(handle, CURLOPT_MAXFILESIZE_LARGE, (curl_off_t)MaxBytes);
    curl_easy_setopt(handle, CURLOPT_WRITEFUNCTION, WriteAudio);
    curl_easy_setopt(handle, CURLOPT_WRITEDATA, &transfer);
    curl_easy_setopt(handle, CURLOPT_NOPROGRESS, 0L);
    curl_easy_setopt(handle, CURLOPT_XFERINFOFUNCTION, AudioProgress);
    curl_easy_setopt(handle, CURLOPT_XFERINFODATA, &transfer);

    NSURL *url = _url;
    NSString *error = nil;
    for (NSUInteger hop = 0; hop <= 3; hop++) {
        error = OblakoDownloadLinkError(url);
        if (error || [self isCancelled])
            break;
        if (hop && (fflush(file) != 0 || ftruncate(fileno(file), 0) != 0 || fseek(file, 0, SEEK_SET) != 0)) {
            error = @"Не удалось записать файл. Проверьте свободное место.";
            break;
        }
        transfer.bytes = 0;
        transfer.tooLarge = NO;
        curl_easy_setopt(handle, CURLOPT_URL, [[url absoluteString] UTF8String]);
        CURLcode code = curl_easy_perform(handle);
        long status = 0, tls = 0;
        curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &status);
        curl_easy_getinfo(handle, CURLINFO_SSL_VERIFYRESULT, &tls);
        OblakoNetworkLog([NSString stringWithFormat:@"Загрузка файла · HTTP %ld · curl %d · TLS %ld · %llu байт",
            status, (int)code, tls, transfer.bytes]);
        if ([self isCancelled])
            break;
        if (transfer.tooLarge || code == CURLE_FILESIZE_EXCEEDED)
            error = @"Файл больше 100 МБ.";
        else if (ferror(file))
            error = @"Не удалось записать файл. Проверьте свободное место.";
        else if (code != CURLE_OK)
            error = @"Не удалось загрузить файл. Проверьте ссылку и подключение.";
        else if (status >= 300 && status < 400) {
            char *redirect = NULL;
            curl_easy_getinfo(handle, CURLINFO_REDIRECT_URL, &redirect);
            if (redirect && hop < 3) {
                url = [NSURL URLWithString:[NSString stringWithUTF8String:redirect]];
                continue;
            }
            error = @"Сервер не выдал прямую ссылку на файл.";
        } else if (status != 200)
            error = [NSString stringWithFormat:@"Сервер вернул HTTP %ld.", status];
        else if (!transfer.bytes)
            error = @"Сервер вернул пустой файл.";
        break;
    }
    curl_easy_cleanup(handle);
    return error;
}

- (NSString *)download
{
    if (![_folder length])
        return @"Папка для файлов недоступна.";
    NSString *pattern = [_folder stringByAppendingPathComponent:@".soundwisp-download-XXXXXX"];
    char *buffer = strdup([pattern fileSystemRepresentation]);
    if (!buffer)
        return @"Не удалось создать временный файл.";
    int fd = mkstemp(buffer);
    if (fd < 0) {
        free(buffer);
        return @"Не удалось создать файл. Проверьте свободное место.";
    }
    NSString *temp = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:buffer length:strlen(buffer)];
    free(buffer);
    FILE *file = fdopen(fd, "wb");
    NSString *error;
    if (file) {
        error = [self fetch:file];
        if (fclose(file) != 0 && !error)
            error = @"Не удалось записать файл. Проверьте свободное место.";
    } else {
        close(fd);
        error = @"Не удалось открыть временный файл.";
    }

    if (!error && ![self isCancelled]) {
        NSString *extension = AudioExtension(temp);
        if (!extension) {
            error = @"По ссылке нет поддерживаемого аудиофайла. Нужен MP3, M4A, AAC, WAV или AIFF.";
        } else {
            NSString *base = DestinationBase(_url);
            error = @"Не удалось сохранить аудиофайл.";
            for (NSUInteger number = 1; number <= 100 && ![self isCancelled]; number++) {
                NSString *name = number == 1 ? base : [NSString stringWithFormat:@"%@ (%lu)", base, (unsigned long)number];
                NSString *path = [_folder stringByAppendingPathComponent:[name stringByAppendingPathExtension:extension]];
                if (link([temp fileSystemRepresentation], [path fileSystemRepresentation]) == 0) {
                    error = nil;
                    break;
                }
                if (errno != EEXIST)
                    break;
            }
        }
    }
    unlink([temp fileSystemRepresentation]);
    return error;
}

- (void)main
{
    @autoreleasepool {
        if ([self isCancelled])
            return;
        NSString *error = [self download];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![self isCancelled])
                _completion(self, error);
        });
    }
}

- (void)dealloc
{
    [_url release];
    [_folder release];
    [_progress release];
    [_completion release];
    [super dealloc];
}
@end

NSOperation *OblakoDownloadAudio(NSURL *url, NSString *folder,
    void (^progress)(NSOperation *, unsigned long long, unsigned long long),
    void (^completion)(NSOperation *, NSString *))
{
    static NSOperationQueue *queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = [[NSOperationQueue alloc] init];
        [queue setMaxConcurrentOperationCount:1];
    });
    NSOperation *operation = [[[OblakoDownloadOperation alloc] initWithURL:url folder:folder
        progress:progress completion:completion] autorelease];
    [queue addOperation:operation];
    return operation;
}

// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoOffline.h"
#import "OblakoPlaylists.h"
#import "OblakoDownload.h"

static NSString *Documents(void)
{
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) lastObject];
}

static BOOL IsAudioFilename(NSString *name)
{
    if (![name isKindOfClass:[NSString class]] || [name hasPrefix:@"."] ||
        ![name isEqualToString:[name lastPathComponent]])
        return NO;
    NSArray *extensions = [NSArray arrayWithObjects:@"mp3", @"m4a", @"aac", @"wav", @"aif", @"aiff", nil];
    return [extensions containsObject:[[name pathExtension] lowercaseString]];
}

NSURL *OblakoOfflineTrackURL(NSDictionary *entry)
{
    NSString *name = [entry objectForKey:@"offlineFile"];
    if (!IsAudioFilename(name))
        return nil;
    NSString *path = [Documents() stringByAppendingPathComponent:name];
    if (!path)
        return nil;
    NSDictionary *info = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    return [[info fileType] isEqualToString:NSFileTypeRegular] && [info fileSize] > 0 ?
        [NSURL fileURLWithPath:path] : nil;
}

@interface OblakoOfflineController : UITableViewController <UIAlertViewDelegate>
@property (nonatomic, assign) id<OblakoLibraryDelegate> playerDelegate;
@end

@implementation OblakoOfflineController {
    NSArray *_tracks;
    NSOperation *_download;
    NSString *_transferText;
}
@synthesize playerDelegate = _playerDelegate;

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Офлайн";
    self.navigationItem.leftBarButtonItem = [[[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(reloadFiles)] autorelease];
    OblakoStyleTable(self.tableView);
    [self updateDownloadControls];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    OblakoStyleTable(self.tableView);
    [self updateTransferText];
    [self reloadFiles];
}

- (void)reloadFiles
{
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:Documents() error:NULL];
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSString *name in [names sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
        if (!IsAudioFilename(name))
            continue;
        NSDictionary *entry = [NSDictionary dictionaryWithObjectsAndKeys:name, @"offlineFile",
            [name stringByDeletingPathExtension], @"title", @"Локальный файл", @"artist", nil];
        if (OblakoOfflineTrackURL(entry))
            [tracks addObject:entry];
    }
    [_tracks release];
    _tracks = [tracks copy];
    UILabel *guide = [[[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 112)] autorelease];
    guide.backgroundColor = OblakoBackgroundColor();
    guide.textColor = OblakoSecondaryTextColor();
    guide.textAlignment = UITextAlignmentCenter;
    guide.font = [UIFont systemFontOfSize:13];
    guide.numberOfLines = 0;
    guide.text = @"Скачайте файл по прямой HTTPS-ссылке\nили перенесите его через «Общие файлы».\nПоддерживаются MP3, M4A, AAC, WAV и AIFF.";
    self.tableView.tableFooterView = guide;
    [self.tableView reloadData];
}

- (void)updateDownloadControls
{
    if (![self isViewLoaded])
        return;
    self.navigationItem.rightBarButtonItem = [[[UIBarButtonItem alloc]
        initWithTitle:_download ? @"Отменить" : @"Скачать"
        style:UIBarButtonItemStyleBordered target:self
        action:_download ? @selector(cancelDownload) : @selector(askForLink)] autorelease];
    [self updateTransferText];
}

- (void)setTransferText:(NSString *)message
{
    NSString *copy = [message copy];
    [_transferText release];
    _transferText = copy;
    [self updateTransferText];
}

- (void)updateTransferText
{
    if (![self isViewLoaded])
        return;
    if (![_transferText length]) {
        self.tableView.tableHeaderView = nil;
        return;
    }
    UILabel *label = (UILabel *)self.tableView.tableHeaderView;
    if (!label) {
        label = [[[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 56)] autorelease];
        label.textAlignment = UITextAlignmentCenter;
        label.font = [UIFont systemFontOfSize:13];
        label.numberOfLines = 0;
        self.tableView.tableHeaderView = label;
    }
    label.backgroundColor = OblakoSurfaceColor();
    label.textColor = OblakoTextColor();
    label.text = _transferText;
}

- (void)askForLink
{
    if (_download)
        return;
    UIAlertView *dialog = [[[UIAlertView alloc] initWithTitle:@"Скачать аудиофайл"
        message:@"Вставьте прямую ссылку на файл, который автор разрешил скачать."
        delegate:self cancelButtonTitle:@"Отмена" otherButtonTitles:@"Скачать", nil] autorelease];
    dialog.alertViewStyle = UIAlertViewStylePlainTextInput;
    UITextField *input = [dialog textFieldAtIndex:0];
    input.placeholder = @"https://…";
    input.keyboardType = UIKeyboardTypeURL;
    input.autocapitalizationType = UITextAutocapitalizationTypeNone;
    input.autocorrectionType = UITextAutocorrectionTypeNo;
    [dialog show];
}

- (void)alertView:(UIAlertView *)dialog clickedButtonAtIndex:(NSInteger)button
{
    if (button == dialog.cancelButtonIndex || _download)
        return;
    NSString *address = [[dialog textFieldAtIndex:0].text
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURL *url = [address length] <= 8192 ? [NSURL URLWithString:address] : nil;
    NSString *error = OblakoDownloadLinkError(url);
    if (error) {
        [self setTransferText:error];
        return;
    }
    _download = [OblakoDownloadAudio(url, Documents(), ^(NSOperation *operation, unsigned long long bytes, unsigned long long total) {
        if (operation != _download)
            return;
        NSString *status = total ? [NSString stringWithFormat:@"Загрузка · %llu%%", MIN(100ULL, bytes * 100 / total)] :
            [NSString stringWithFormat:@"Загрузка · %.1f МБ", (double)bytes / (1024 * 1024)];
        [self setTransferText:status];
    }, ^(NSOperation *operation, NSString *failure) {
        if (operation != _download)
            return;
        [_download release];
        _download = nil;
        [self setTransferText:failure ? failure : @"Файл добавлен в «Офлайн»."];
        [self updateDownloadControls];
        if ([self isViewLoaded])
            [self reloadFiles];
    }) retain];
    [self setTransferText:@"Подключаемся…"];
    [self updateDownloadControls];
}

- (void)cancelDownload
{
    [_download cancel];
    [_download release];
    _download = nil;
    [self setTransferText:@"Загрузка отменена."];
    [self updateDownloadControls];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section
{
    (void)table;
    (void)section;
    return (NSInteger)[_tracks count];
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index
{
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"Offline"];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Offline"] autorelease];
    }
    OblakoStyleCell(cell);
    NSDictionary *entry = [_tracks objectAtIndex:index.row];
    cell.textLabel.text = [entry objectForKey:@"title"];
    cell.detailTextLabel.text = [[[entry objectForKey:@"offlineFile"] pathExtension] uppercaseString];
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index
{
    [table deselectRowAtIndexPath:index animated:YES];
    if (![self.playerDelegate openOblakoPlaylist:_tracks atIndex:(NSUInteger)index.row]) {
        UIAlertView *notice = [[[UIAlertView alloc] initWithTitle:@"Файл недоступен"
            message:@"Проверьте, остался ли файл в «Общих файлах»." delegate:nil
            cancelButtonTitle:@"Закрыть" otherButtonTitles:nil] autorelease];
        [notice show];
    }
}

- (void)dealloc
{
    [_download cancel];
    [_download release];
    [_transferText release];
    [_tracks release];
    [super dealloc];
}
@end

UIViewController *OblakoOfflineLibrary(id<OblakoLibraryDelegate> delegate)
{
    OblakoOfflineController *controller = [[[OblakoOfflineController alloc] initWithStyle:UITableViewStylePlain] autorelease];
    controller.playerDelegate = delegate;
    return controller;
}

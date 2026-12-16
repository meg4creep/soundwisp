// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoLocalization.h"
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
    NSString *_transferStatus;
    NSError *_transferError;
    unsigned long long _transferBytes, _transferTotal;
    BOOL _hasProgress;
}
@synthesize playerDelegate = _playerDelegate;

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = OblakoL(@"offline");
    self.navigationItem.leftBarButtonItem = [[[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(reloadFiles)] autorelease];
    OblakoStyleTable(self.tableView);
    [self updateDownloadControls];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    OblakoStyleTable(self.tableView);
    self.title = OblakoL(@"offline");
    [self updateDownloadControls];
    OblakoStyleNavigation(self.navigationController);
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
            [name stringByDeletingPathExtension], @"title", nil];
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
    guide.text = OblakoL(@"offline-guide");
    self.tableView.tableFooterView = guide;
    [self.tableView reloadData];
}

- (void)updateDownloadControls
{
    if (![self isViewLoaded])
        return;
    self.navigationItem.rightBarButtonItem = [[[UIBarButtonItem alloc]
        initWithTitle:_download ? OblakoL(@"cancel") : OblakoL(@"download")
        style:UIBarButtonItemStyleBordered target:self
        action:_download ? @selector(cancelDownload) : @selector(askForLink)] autorelease];
    [self updateTransferText];
}

- (void)setTransferStatus:(NSString *)status error:(NSError *)error
{
    _transferStatus = status;
    [_transferError release];
    _transferError = [error retain];
    _hasProgress = NO;
    [self updateTransferText];
}

- (void)updateTransferText
{
    if (![self isViewLoaded])
        return;
    NSString *message = OblakoErrorText(_transferError) ?: OblakoL(_transferStatus);
    if (_hasProgress)
        message = _transferTotal ?
            [NSString stringWithFormat:OblakoL(@"download-progress-percent"), MIN(100ULL, _transferBytes * 100 / _transferTotal)] :
            [NSString stringWithFormat:OblakoL(@"download-progress-mb"), (double)_transferBytes / (1024 * 1024)];
    if (![message length]) {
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
    label.text = message;
}

- (void)askForLink
{
    if (_download)
        return;
    UIAlertView *dialog = [[[UIAlertView alloc] initWithTitle:OblakoL(@"download-audio")
        message:OblakoL(@"download-prompt")
        delegate:self cancelButtonTitle:OblakoL(@"cancel-dialog") otherButtonTitles:OblakoL(@"download"), nil] autorelease];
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
    NSError *error = OblakoDownloadLinkError(url);
    if (error) {
        [self setTransferStatus:nil error:error];
        return;
    }
    _download = [OblakoDownloadAudio(url, Documents(), ^(NSOperation *operation, unsigned long long bytes, unsigned long long total) {
        if (operation != _download)
            return;
        _transferBytes = bytes;
        _transferTotal = total;
        _hasProgress = YES;
        [self updateTransferText];
    }, ^(NSOperation *operation, NSError *failure) {
        if (operation != _download)
            return;
        [_download release];
        _download = nil;
        [self setTransferStatus:failure ? nil : @"download-complete" error:failure];
        [self updateDownloadControls];
        if ([self isViewLoaded])
            [self reloadFiles];
    }) retain];
    [self setTransferStatus:@"connecting" error:nil];
    [self updateDownloadControls];
}

- (void)cancelDownload
{
    [_download cancel];
    [_download release];
    _download = nil;
    [self setTransferStatus:@"download-cancelled" error:nil];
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
        UIAlertView *notice = [[[UIAlertView alloc] initWithTitle:OblakoL(@"file-unavailable")
            message:OblakoL(@"check-file-sharing") delegate:nil
            cancelButtonTitle:OblakoL(@"close") otherButtonTitles:nil] autorelease];
        [notice show];
    }
}

- (void)dealloc
{
    [_download cancel];
    [_download release];
    [_transferError release];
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

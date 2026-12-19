// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoLocalization.h"
#import "OblakoPlaylists.h"
#import "OblakoNetwork.h"
#import "OblakoPreferences.h"

static NSString *const PlaylistsKey = @"soundwisp.playlists";
static NSString *const NameKey = @"name";
static NSString *const TracksKey = @"tracks";
static NSString *const URLKey = @"url";
static NSString *const TitleKey = @"title";
static NSString *const ArtistKey = @"artist";

UIColor *OblakoBackgroundColor(void) { return [UIColor colorWithWhite:OblakoLightTheme() ? 0.96 : 0.08 alpha:1]; }
UIColor *OblakoSurfaceColor(void) { return [UIColor colorWithWhite:OblakoLightTheme() ? 1 : 0.13 alpha:1]; }
UIColor *OblakoTextColor(void) { return [UIColor colorWithWhite:OblakoLightTheme() ? 0.11 : 1 alpha:1]; }
UIColor *OblakoSecondaryTextColor(void) { return [UIColor colorWithWhite:OblakoLightTheme() ? 0.34 : 0.73 alpha:1]; }
UIColor *OblakoPlaceholderColor(void) { return [UIColor colorWithWhite:OblakoLightTheme() ? 0.90 : 0.23 alpha:1]; }
UIColor *OblakoAccentColor(void)
{
    return OblakoLightTheme() ? [UIColor colorWithRed:0.68 green:0.23 blue:0.06 alpha:1] :
        [UIColor colorWithRed:1 green:0.50 blue:0.22 alpha:1];
}

UIImage *OblakoFlatColorImage(UIColor *color)
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 1), NO, 0);
    [color setFill];
    UIRectFill(CGRectMake(0, 0, 1, 1));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@interface OblakoNavigationTitle : UILabel
@end
@implementation OblakoNavigationTitle
@end

void OblakoStyleNavigation(UINavigationController *navigation)
{
    UINavigationBar *bar = navigation.navigationBar;
    BOOL light = OblakoLightTheme();
    bar.barStyle = light ? UIBarStyleDefault : UIBarStyleBlack;
    bar.translucent = NO;
    bar.tintColor = light ? OblakoAccentColor() : OblakoSurfaceColor();
    UIImage *background = light ? OblakoFlatColorImage(OblakoSurfaceColor()) : nil;
    [bar setBackgroundImage:background forBarMetrics:UIBarMetricsDefault];
    [bar setBackgroundImage:background forBarMetrics:UIBarMetricsLandscapePhone];
    UIColor *text = OblakoTextColor();
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 130000
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *appearance = [[[UINavigationBarAppearance alloc] init] autorelease];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = OblakoSurfaceColor();
        appearance.titleTextAttributes = @{NSForegroundColorAttributeName: text};
        bar.standardAppearance = appearance;
        bar.compactAppearance = appearance;
        bar.scrollEdgeAppearance = appearance;
        if (@available(iOS 15.0, *))
            bar.compactScrollEdgeAppearance = appearance;
    }
#endif
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 70000
    if (@available(iOS 7.0, *))
        bar.tintColor = OblakoAccentColor();
#endif
    bar.titleTextAttributes = @{UITextAttributeTextColor: text,
        UITextAttributeTextShadowColor: light ? [UIColor clearColor] : [UIColor blackColor]};
    // Older UIKit keeps the title view of an item already on the stack.
    for (UINavigationItem *item in bar.items) {
        if (![item.title length] || (item.titleView && ![item.titleView isKindOfClass:[OblakoNavigationTitle class]]))
            continue;
        UILabel *title = (UILabel *)item.titleView;
        if (!title) {
            title = [[[OblakoNavigationTitle alloc] initWithFrame:CGRectZero] autorelease];
            title.backgroundColor = [UIColor clearColor];
            title.font = [UIFont boldSystemFontOfSize:20];
            title.textAlignment = OblakoTextCenter;
            title.lineBreakMode = OblakoTextTruncate;
        }
        title.text = item.title;
        title.textColor = text;
        title.shadowColor = light ? nil : [UIColor blackColor];
        title.shadowOffset = CGSizeMake(0, -1);
        [title sizeToFit];
        CGRect frame = title.frame;
        CGFloat width = CGRectGetWidth(bar.bounds);
        frame.size.width = MIN(frame.size.width, width > 100 ? width - 100 : 200);
        title.frame = frame;
        if (!item.titleView)
            item.titleView = title;
    }
}

void OblakoStyleTable(UITableView *table)
{
    table.backgroundColor = OblakoBackgroundColor();
    BOOL light = OblakoLightTheme();
    table.separatorColor = [UIColor colorWithWhite:light ? 0.87 : 0.24 alpha:1];
    table.indicatorStyle = light ? UIScrollViewIndicatorStyleBlack : UIScrollViewIndicatorStyleWhite;
    table.rowHeight = 58;
}

void OblakoStyleCell(UITableViewCell *cell)
{
    cell.backgroundColor = OblakoSurfaceColor();
    UIView *background = cell.backgroundView ?: [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    background.backgroundColor = OblakoSurfaceColor();
    cell.backgroundView = background;
    cell.contentView.backgroundColor = [UIColor clearColor];
    cell.contentView.opaque = NO;
    cell.textLabel.backgroundColor = [UIColor clearColor];
    cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    cell.textLabel.opaque = cell.detailTextLabel.opaque = NO;
    BOOL light = OblakoLightTheme();
    cell.textLabel.textColor = OblakoTextColor();
    cell.detailTextLabel.textColor = OblakoSecondaryTextColor();
    cell.textLabel.highlightedTextColor = OblakoTextColor();
    cell.detailTextLabel.highlightedTextColor = OblakoTextColor();
    UIView *selection = cell.selectedBackgroundView ?: [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    selection.backgroundColor = light ? [UIColor colorWithRed:0.99 green:0.91 blue:0.86 alpha:1] :
        [UIColor colorWithRed:0.35 green:0.18 blue:0.10 alpha:1];
    cell.selectedBackgroundView = selection;

    static UIImage *chevrons[2];
    if (!chevrons[light]) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 20), NO, 0);
        [(light ? OblakoAccentColor() : [UIColor colorWithRed:1 green:0.75 blue:0.58 alpha:1]) setStroke];
        UIBezierPath *path = [UIBezierPath bezierPath];
        path.lineWidth = 2;
        path.lineCapStyle = kCGLineCapRound;
        path.lineJoinStyle = kCGLineJoinRound;
        [path moveToPoint:CGPointMake(5, 5)];
        [path addLineToPoint:CGPointMake(10, 10)];
        [path addLineToPoint:CGPointMake(5, 15)];
        [path stroke];
        chevrons[light] = [UIGraphicsGetImageFromCurrentImageContext() retain];
        UIGraphicsEndImageContext();
    }
    UIImageView *disclosure = [cell.accessoryView isKindOfClass:[UIImageView class]] ? (UIImageView *)cell.accessoryView :
        [[[UIImageView alloc] initWithImage:chevrons[light]] autorelease];
    disclosure.image = chevrons[light];
    cell.accessoryView = disclosure;
}

static BOOL HasArtist(NSDictionary *entry)
{
    id artist = [entry objectForKey:ArtistKey];
    return [artist isKindOfClass:[NSString class]] && [artist length] > 0;
}

static NSURL *SavedTrackURL(NSDictionary *entry)
{
    id address = [entry objectForKey:URLKey];
    return [address isKindOfClass:[NSString class]] ?
        OblakoPublicTrackURL([NSURL URLWithString:address]) : nil;
}

static NSMutableArray *LoadPlaylists(void)
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSArray *stored = [defaults arrayForKey:PlaylistsKey];
    NSMutableArray *lists = stored ? [NSMutableArray arrayWithArray:stored] : [NSMutableArray array];
    NSString *migration = @"soundwisp.migratedSavedTracks";
    if (![defaults boolForKey:migration]) {
        NSMutableArray *tracks = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        for (id entry in [defaults arrayForKey:@"SavedSounds"]) {
            if (![entry isKindOfClass:[NSDictionary class]])
                continue;
            NSURL *url = SavedTrackURL(entry);
            NSString *address = [url absoluteString];
            if (!address || [seen containsObject:address])
                continue;
            [seen addObject:address];
            id title = [entry objectForKey:TitleKey];
            NSMutableDictionary *track = [NSMutableDictionary dictionaryWithObjectsAndKeys:address, URLKey,
                [title isKindOfClass:[NSString class]] && [title length] ? title : [url lastPathComponent], TitleKey, nil];
            if (HasArtist(entry))
                [track setObject:[entry objectForKey:ArtistKey] forKey:ArtistKey];
            [tracks addObject:track];
        }
        if ([tracks count]) {
            NSString *name = OblakoL(@"saved-playlist");
            NSUInteger suffix = 2;
            NSArray *names = [lists valueForKey:NameKey];
            while ([names containsObject:name])
                name = [NSString stringWithFormat:OblakoL(@"saved-playlist-number"), (unsigned long)suffix++];
            [lists addObject:[NSDictionary dictionaryWithObjectsAndKeys:name, NameKey, tracks, TracksKey, nil]];
            [defaults setObject:lists forKey:PlaylistsKey];
        }
        [defaults setBool:YES forKey:migration];
    }
    return lists;
}

static void SavePlaylists(NSArray *lists)
{
    [[NSUserDefaults standardUserDefaults] setObject:lists forKey:PlaylistsKey];
    OblakoNetworkLog(OblakoL(@"log-playlists-saved"));
}

static NSInteger PlaylistIndex(NSArray *lists, NSString *name)
{
    for (NSUInteger index = 0; index < [lists count]; index++) {
        if ([[[lists objectAtIndex:index] objectForKey:NameKey] caseInsensitiveCompare:name] == NSOrderedSame)
            return (NSInteger)index;
    }
    return NSNotFound;
}

static void PlaylistMessage(NSString *text)
{
    UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:text message:nil delegate:nil
        cancelButtonTitle:OblakoL(@"close") otherButtonTitles:nil] autorelease];
    [alert show];
}

@interface SCPlaylistsController : UITableViewController <UIAlertViewDelegate>
@property (nonatomic, assign) id<OblakoLibraryDelegate> browserDelegate;
@property (nonatomic, copy) NSString *playlistName;
@property (nonatomic, retain) NSDictionary *trackToAdd;
@property (nonatomic, retain) NSArray *rows;
@end

@implementation SCPlaylistsController {
    NSMutableSet *_attemptedArtists;
    BOOL _resolvingArtist;
}
@synthesize browserDelegate = _browserDelegate, playlistName = _playlistName, trackToAdd = _trackToAdd, rows = _rows;

- (void)viewDidLoad
{
    [super viewDidLoad];
    OblakoStyleTable(self.tableView);
    self.title = self.playlistName ? self.playlistName : (self.trackToAdd ? OblakoL(@"choose-playlist") : OblakoL(@"playlists"));
    self.navigationItem.backBarButtonItem = [[[UIBarButtonItem alloc] initWithTitle:OblakoL(@"back")
        style:UIBarButtonItemStyleBordered target:nil action:NULL] autorelease];
    if (!self.playlistName) {
        UIBarButtonItem *add = [[[UIBarButtonItem alloc] initWithTitle:OblakoL(@"new")
            style:UIBarButtonItemStyleBordered target:self action:@selector(createPlaylist)] autorelease];
        add.tintColor = OblakoAccentColor();
        self.navigationItem.rightBarButtonItem = add;
    }
}

- (void)updateLanguage
{
    self.title = self.playlistName ?: (self.trackToAdd ? OblakoL(@"choose-playlist") : OblakoL(@"playlists"));
    self.navigationItem.backBarButtonItem.title = OblakoL(@"back");
    self.navigationItem.rightBarButtonItem.title = OblakoL(@"new");
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    for (UIViewController *controller in self.navigationController.viewControllers) {
        if ([controller isKindOfClass:[SCPlaylistsController class]])
            [(SCPlaylistsController *)controller updateLanguage];
    }
    OblakoStyleNavigation(self.navigationController);
    OblakoStyleTable(self.tableView);
    self.navigationItem.rightBarButtonItem.tintColor = OblakoAccentColor();
    [self reloadRows];
}

- (void)reloadRows
{
    NSArray *lists = LoadPlaylists();
    if (self.playlistName) {
        NSInteger index = PlaylistIndex(lists, self.playlistName);
        self.rows = index == NSNotFound ? nil : [[lists objectAtIndex:index] objectForKey:TracksKey];
    } else {
        self.rows = lists;
    }
    if ([self.rows count]) {
        self.tableView.tableFooterView = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    } else {
        UILabel *hint = [[[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 78)] autorelease];
        hint.textAlignment = OblakoTextCenter;
        hint.numberOfLines = 0;
        hint.textColor = OblakoSecondaryTextColor();
        hint.backgroundColor = OblakoBackgroundColor();
        hint.text = self.playlistName ? OblakoL(@"empty-playlist") : OblakoL(@"empty-playlists");
        self.tableView.tableFooterView = hint;
    }
    [self.tableView reloadData];
}

- (void)createPlaylist
{
    UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:OblakoL(@"new-playlist") message:nil delegate:self
        cancelButtonTitle:OblakoL(@"cancel-dialog") otherButtonTitles:OblakoL(@"create"), nil] autorelease];
    alert.alertViewStyle = UIAlertViewStylePlainTextInput;
    [alert textFieldAtIndex:0].placeholder = OblakoL(@"playlist-name");
    [alert show];
}

- (BOOL)alertViewShouldEnableFirstOtherButton:(UIAlertView *)alert
{
    return [[[[alert textFieldAtIndex:0] text] stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0;
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)button
{
    if (button == alert.cancelButtonIndex)
        return;
    NSString *name = [[alert textFieldAtIndex:0].text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![name length])
        return;
    NSMutableArray *lists = LoadPlaylists();
    if (PlaylistIndex(lists, name) != NSNotFound) {
        PlaylistMessage(OblakoL(@"playlist-already-exists"));
        return;
    }
    NSArray *tracks = self.trackToAdd ? [NSArray arrayWithObject:self.trackToAdd] : [NSArray array];
    [lists addObject:[NSDictionary dictionaryWithObjectsAndKeys:name, NameKey, tracks, TracksKey, nil]];
    SavePlaylists(lists);
    if (self.trackToAdd)
        [self.navigationController popViewControllerAnimated:YES];
    else
        [self reloadRows];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section
{
    (void)table;
    (void)section;
    return [self.rows count];
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)row
{
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"playlist"];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"playlist"] autorelease];
    }
    OblakoStyleCell(cell);
    NSDictionary *entry = [self.rows objectAtIndex:row.row];
    cell.textLabel.text = [entry objectForKey:self.playlistName ? TitleKey : NameKey];
    cell.detailTextLabel.text = self.playlistName ? OblakoArtistForTrack(entry) :
        [NSString stringWithFormat:OblakoL(@"playlist-track-count"), (unsigned long)[[entry objectForKey:TracksKey] count]];
    return cell;
}

- (void)restoreArtistForRow:(NSUInteger)row
{
    if (!self.playlistName || _resolvingArtist || row >= [self.rows count])
        return;
    NSDictionary *entry = [self.rows objectAtIndex:row];
    if (HasArtist(entry))
        return;
    NSURL *url = SavedTrackURL(entry);
    if (!url || [_attemptedArtists containsObject:url])
        return;
    if (!_attemptedArtists)
        _attemptedArtists = [[NSMutableSet alloc] init];
    [_attemptedArtists addObject:url];
    _resolvingArtist = YES;
    OblakoFetchTrackMetadata(url, ^(NSString *title, NSString *artist, NSURL *thumbnail) {
        (void)title;
        (void)thumbnail;
        if (artist)
            [self saveRestoredArtist:artist forURL:url];
        _resolvingArtist = NO;
        if ([self isViewLoaded] && self.view.window) {
            for (NSIndexPath *index in [self.tableView indexPathsForVisibleRows])
                [self restoreArtistForRow:(NSUInteger)index.row];
        }
    });
}

- (void)saveRestoredArtist:(NSString *)artist forURL:(NSURL *)url
{
    NSMutableArray *lists = LoadPlaylists();
    NSInteger index = PlaylistIndex(lists, self.playlistName);
    if (index == NSNotFound)
        return;
    NSDictionary *list = [lists objectAtIndex:index];
    NSMutableArray *tracks = [NSMutableArray arrayWithArray:[list objectForKey:TracksKey]];
    BOOL changed = NO;
    for (NSUInteger row = 0; row < [tracks count]; row++) {
        NSDictionary *entry = [tracks objectAtIndex:row];
        if (HasArtist(entry) || ![url isEqual:SavedTrackURL(entry)])
            continue;
        NSMutableDictionary *updated = [[entry mutableCopy] autorelease];
        [updated setObject:artist forKey:ArtistKey];
        [tracks replaceObjectAtIndex:row withObject:updated];
        changed = YES;
    }
    if (!changed)
        return;
    NSMutableDictionary *updated = [[list mutableCopy] autorelease];
    [updated setObject:tracks forKey:TracksKey];
    [lists replaceObjectAtIndex:index withObject:updated];
    SavePlaylists(lists);
    self.rows = tracks;
    if ([self isViewLoaded]) {
        for (NSIndexPath *path in [self.tableView indexPathsForVisibleRows]) {
            if ((NSUInteger)path.row < [tracks count]) {
                UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:path];
                cell.detailTextLabel.text = OblakoArtistForTrack([tracks objectAtIndex:path.row]);
            }
        }
    }
}

- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)row
{
    (void)table;
    (void)cell;
    [self restoreArtistForRow:(NSUInteger)row.row];
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)row
{
    [table deselectRowAtIndexPath:row animated:YES];
    NSDictionary *entry = [self.rows objectAtIndex:row.row];
    if (self.playlistName) {
        if (![self.browserDelegate openOblakoPlaylist:self.rows atIndex:(NSUInteger)row.row])
            PlaylistMessage(OblakoL(@"open-track-error"));
        return;
    }
    NSString *name = [entry objectForKey:NameKey];
    if (!self.trackToAdd) {
        SCPlaylistsController *tracks = [[[SCPlaylistsController alloc] initWithStyle:UITableViewStylePlain] autorelease];
        tracks.playlistName = name;
        tracks.browserDelegate = self.browserDelegate;
        [self.navigationController pushViewController:tracks animated:YES];
        return;
    }
    NSMutableArray *lists = LoadPlaylists();
    NSInteger index = PlaylistIndex(lists, name);
    if (index == NSNotFound) {
        [self reloadRows];
        return;
    }
    NSMutableArray *tracks = [NSMutableArray arrayWithArray:[[lists objectAtIndex:index] objectForKey:TracksKey]];
    for (NSDictionary *track in tracks) {
        if ([[track objectForKey:URLKey] isEqual:[self.trackToAdd objectForKey:URLKey]]) {
            PlaylistMessage(OblakoL(@"track-already-saved"));
            return;
        }
    }
    [tracks addObject:self.trackToAdd];
    [lists replaceObjectAtIndex:index withObject:
        [NSDictionary dictionaryWithObjectsAndKeys:name, NameKey, tracks, TracksKey, nil]];
    SavePlaylists(lists);
    [self.navigationController popViewControllerAnimated:YES];
}

- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)row
{
    (void)table;
    (void)row;
    return self.trackToAdd == nil;
}

- (NSString *)tableView:(UITableView *)table titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)row
{
    (void)table;
    (void)row;
    return OblakoL(@"delete");
}

- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)row
{
    (void)table;
    if (style != UITableViewCellEditingStyleDelete || self.trackToAdd)
        return;
    NSDictionary *entry = [self.rows objectAtIndex:row.row];
    NSMutableArray *lists = LoadPlaylists();
    NSString *name = self.playlistName ? self.playlistName : [entry objectForKey:NameKey];
    NSInteger index = PlaylistIndex(lists, name);
    if (index == NSNotFound)
        return;
    if (self.playlistName) {
        NSMutableArray *tracks = [NSMutableArray arrayWithArray:[[lists objectAtIndex:index] objectForKey:TracksKey]];
        [tracks removeObject:entry];
        [lists replaceObjectAtIndex:index withObject:
            [NSDictionary dictionaryWithObjectsAndKeys:name, NameKey, tracks, TracksKey, nil]];
    } else {
        [lists removeObjectAtIndex:index];
    }
    SavePlaylists(lists);
    [self reloadRows];
}

- (void)dealloc
{
    [_playlistName release];
    [_trackToAdd release];
    [_rows release];
    [_attemptedArtists release];
    [super dealloc];
}
@end

UIViewController *OblakoPlaylists(id<OblakoLibraryDelegate> delegate)
{
    SCPlaylistsController *controller = [[[SCPlaylistsController alloc] initWithStyle:UITableViewStylePlain] autorelease];
    controller.browserDelegate = delegate;
    return controller;
}

void OblakoChoosePlaylist(UIViewController *source, NSURL *url, NSString *title, NSString *artist)
{
    if (!url)
        return;
    SCPlaylistsController *controller = (SCPlaylistsController *)OblakoPlaylists(nil);
    NSString *name = [title length] ? title : [url lastPathComponent];
    NSMutableDictionary *track = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        name, TitleKey, [url absoluteString], URLKey, nil];
    if ([artist isKindOfClass:[NSString class]] && [artist length])
        [track setObject:artist forKey:ArtistKey];
    controller.trackToAdd = track;
    [source.navigationController pushViewController:controller animated:YES];
    if (![title length]) {
        OblakoFetchTrackMetadata(url, ^(NSString *resolvedTitle, NSString *resolvedArtist, NSURL *thumbnail) {
            (void)thumbnail;
            if ([resolvedTitle length])
                [track setObject:resolvedTitle forKey:TitleKey];
            if (resolvedArtist && !HasArtist(track))
                [track setObject:resolvedArtist forKey:ArtistKey];
        });
    }
}

@protocol SoundwispActivityController
- (id)initWithActivityItems:(NSArray *)items applicationActivities:(NSArray *)activities;
@end

void OblakoShareTrack(UIViewController *source, NSURL *url)
{
    if (!url)
        return;
    Class activity = NSClassFromString(@"UIActivityViewController");
    if (activity && UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPhone) {
        UIViewController *sheet = (UIViewController *)[(id<SoundwispActivityController>)[activity alloc]
            initWithActivityItems:[NSArray arrayWithObject:url] applicationActivities:nil];
        if (sheet) {
            [source presentViewController:sheet animated:YES completion:nil];
            [sheet release];
            return;
        }
    }
    [UIPasteboard generalPasteboard].string = [url absoluteString];
    PlaylistMessage(OblakoL(@"link-copied"));
}

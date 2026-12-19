// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoLocalization.h"
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#import "OblakoLibrary.h"
#import "OblakoNetwork.h"
#import "OblakoPlaylists.h"
#import "OblakoSettings.h"
#import "OblakoPlayer.h"
#import "OblakoPreferences.h"
#import "OblakoSearch.h"
#import "OblakoOffline.h"

static NSString *EscapeQuery(NSString *value)
{
    CFStringRef escaped = CFURLCreateStringByAddingPercentEscapes(kCFAllocatorDefault,
        (CFStringRef)value, NULL, CFSTR(":/?&=;+%#@[]!'()*,$<>"), kCFStringEncodingUTF8);
    return [(NSString *)escaped autorelease];
}

NSURL *OblakoPublicTrackURL(NSURL *url)
{
    NSString *host = [[url host] lowercaseString];
    if (!([[url scheme] isEqualToString:@"https"] &&
        ([host isEqualToString:@"soundcloud.com"] || [host isEqualToString:@"www.soundcloud.com"] ||
         [host isEqualToString:@"m.soundcloud.com"])) ||
        [url port] || [url user] || [url password])
        return nil;
    NSArray *path = [[url path] pathComponents];
    if ([path count] != 3)
        return nil;
    NSString *artist = [path objectAtIndex:1];
    NSString *track = [path objectAtIndex:2];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"] invertedSet];
    if (![artist length] || ![track length] ||
        [artist rangeOfCharacterFromSet:invalid].location != NSNotFound ||
        [track rangeOfCharacterFromSet:invalid].location != NSNotFound)
        return nil;
    NSArray *sections = [NSArray arrayWithObjects:@"tracks", @"sets", @"albums", @"likes",
        @"reposts", @"popular-tracks", @"followers", @"following", @"comments", nil];
    NSArray *siteRoutes = [NSArray arrayWithObjects:@"discover", @"search", @"you", @"settings",
        @"upload", @"pages", @"terms-of-use", @"signin", @"charts", @"stream", nil];
    if ([sections containsObject:[track lowercaseString]] || [siteRoutes containsObject:[artist lowercaseString]])
        return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://soundcloud.com/%@/%@", artist, track]];
}

NSURL *OblakoPlayerURL(NSURL *url)
{
    NSString *address = [OblakoPublicTrackURL(url) absoluteString];
    if (![address length])
        return nil;
    return [NSURL URLWithString:[@"https://w.soundcloud.com/player/?auto_play=true&show_artwork=false&show_comments=false&download=false&url="
        stringByAppendingString:EscapeQuery(address)]];
}

NSURL *OblakoWidgetTrackURL(NSURL *url)
{
    NSString *path = [url path];
    if (![[url scheme] isEqualToString:@"https"] || ![[url host] isEqualToString:@"w.soundcloud.com"] ||
        !([path isEqualToString:@"/player"] || [path isEqualToString:@"/player/"]) ||
        [url port] || [url user] || [url password])
        return nil;
    for (NSString *part in [[url query] componentsSeparatedByString:@"&"]) {
        if ([part hasPrefix:@"url="]) {
            NSString *address = [[part substringFromIndex:4] stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
            return [address length] ? OblakoPublicTrackURL([NSURL URLWithString:address]) : nil;
        }
    }
    return nil;
}

NSString *OblakoArtistForTrack(NSDictionary *entry)
{
    id artist = [entry objectForKey:@"artist"];
    if ([artist isKindOfClass:[NSString class]] && [artist length])
        return artist;
    id address = [entry objectForKey:@"url"];
    NSURL *url = [address isKindOfClass:[NSString class]] ?
        OblakoPublicTrackURL([NSURL URLWithString:address]) : nil;
    return url ? [[[url path] pathComponents] objectAtIndex:1] : OblakoL(@"unknown-artist");
}

static NSString *EmbedText(id value, NSUInteger limit)
{
    if (![value isKindOfClass:[NSString class]])
        return nil;
    NSString *text = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([text length] > limit)
        text = [text substringWithRange:[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, limit)]];
    return [text length] ? text : nil;
}

NSOperation *OblakoFetchTrackMetadata(NSURL *url,
    void (^completion)(NSString *title, NSString *artist, NSURL *thumbnail))
{
    url = OblakoPublicTrackURL(url);
    if (!url) {
        completion(nil, nil, nil);
        return nil;
    }
    return OblakoFetchEmbed(EscapeQuery([url absoluteString]), ^(NSData *data) {
        id payload = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        NSDictionary *metadata = [payload isKindOfClass:[NSDictionary class]] ? payload : nil;
        NSString *image = EmbedText([metadata objectForKey:@"thumbnail_url"], 2048);
        completion(EmbedText([metadata objectForKey:@"title"], 180),
                   EmbedText([metadata objectForKey:@"author_name"], 120),
                   image ? [NSURL URLWithString:image] : nil);
    });
}

@interface SCSearchCell : UITableViewCell
@property (nonatomic, copy) NSString *artworkKey;
@property (nonatomic, readonly) UIImageView *cover;
@end

@implementation SCSearchCell {
    UIImageView *_cover;
}
@synthesize artworkKey = _artworkKey, cover = _cover;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier
{
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self) {
        _cover = [[[UIImageView alloc] initWithFrame:CGRectZero] autorelease];
        _cover.contentMode = UIViewContentModeScaleAspectFill;
        _cover.clipsToBounds = YES;
        _cover.layer.cornerRadius = 4;
        _cover.isAccessibilityElement = NO;
        [self.contentView addSubview:_cover];
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    _cover.frame = CGRectMake(11, floor((bounds.size.height - 38) / 2), 38, 38);
    for (UILabel *label in @[self.textLabel, self.detailTextLabel]) {
        CGRect frame = label.frame;
        frame.origin.x = 59;
        frame.size.width = MAX(0, bounds.size.width - 64);
        label.frame = frame;
    }
}

- (void)dealloc
{
    [_artworkKey release];
    [super dealloc];
}
@end

static NSString *CategoryTitle(OblakoSearchCategory category)
{
    return [@[OblakoL(@"all"), OblakoL(@"tracks"), OblakoL(@"profiles"), OblakoL(@"playlists")] objectAtIndex:category];
}

@interface SCCollectionController : UITableViewController
- (id)initWithEntry:(NSDictionary *)entry category:(OblakoSearchCategory)category
    delegate:(id<OblakoLibraryDelegate>)delegate;
@end

@implementation SCCollectionController {
    NSURL *_url;
    OblakoSearchCategory _category;
    id<OblakoLibraryDelegate> _browserDelegate;
    NSMutableArray *_tracks;
    NSOperation *_request;
    NSError *_error;
    NSUInteger _offset;
    BOOL _hasMore;
}

- (id)initWithEntry:(NSDictionary *)entry category:(OblakoSearchCategory)category
    delegate:(id<OblakoLibraryDelegate>)delegate
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = [entry objectForKey:@"title"];
        _url = [[NSURL alloc] initWithString:[entry objectForKey:@"url"]];
        _category = category;
        _browserDelegate = delegate;
    }
    return self;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    OblakoStyleTable(self.tableView);
    if (!_tracks && !_request && !_error)
        [self loadTracks];
    else
        [self.tableView reloadData];
}

- (void)reloadTracks
{
    if (![self isViewLoaded])
        return;
    UITableView *table = self.tableView;
    CGPoint offset = table.contentOffset;
    [table reloadData];
    [table layoutIfNeeded];
    CGFloat top = -table.contentInset.top;
    CGFloat bottom = MAX(top, table.contentSize.height + table.contentInset.bottom - table.bounds.size.height);
    table.contentOffset = CGPointMake(offset.x, MIN(bottom, MAX(top, offset.y)));
}

- (void)finishRequestWithError:(NSError *)error
{
    [_request release];
    _request = nil;
    [_error release];
    _error = [error copy];
    [self reloadTracks];
}

- (void)loadTracks
{
    if (!_tracks) {
        _request = [OblakoCollectionTracks(_url, _category, ^(NSOperation *operation, NSArray *entries, NSError *error) {
            if (operation != _request)
                return;
            if (!error) {
                _tracks = [entries mutableCopy];
                _hasMore = [_tracks count] > 0;
            }
            [self finishRequestWithError:error];
        }) retain];
    } else {
        _request = [OblakoCollectionMore(_url, _category, _offset, _tracks,
            ^(NSOperation *operation, NSArray *entries, NSUInteger offset, BOOL hasMore, NSError *error) {
                if (operation != _request)
                    return;
                [_tracks addObjectsFromArray:entries];
                _offset = offset;
                _hasMore = hasMore;
                [self finishRequestWithError:error];
            }) retain];
    }
    if (!_request) {
        _hasMore = NO;
        [self finishRequestWithError:_tracks ? nil : OblakoError(@"public-link-unavailable", 0)];
    }
    [self reloadTracks];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section
{
    return [_tracks count] + (_hasMore || ![_tracks count]);
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index
{
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"CollectionRow"];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
            reuseIdentifier:@"CollectionRow"] autorelease];
        cell.detailTextLabel.numberOfLines = 2;
    }
    OblakoStyleCell(cell);
    cell.accessibilityTraits &= ~UIAccessibilityTraitButton;
    if ((NSUInteger)index.row < [_tracks count]) {
        NSDictionary *entry = [_tracks objectAtIndex:index.row];
        cell.selectionStyle = UITableViewCellSelectionStyleGray;
        cell.textLabel.text = [entry objectForKey:@"title"];
        cell.detailTextLabel.text = OblakoArtistForTrack(entry);
    } else {
        BOOL actionable = !_request && (_hasMore || _error);
        cell.accessoryView = nil;
        cell.selectionStyle = actionable ? UITableViewCellSelectionStyleGray : UITableViewCellSelectionStyleNone;
        cell.textLabel.textColor = actionable ? OblakoAccentColor() : OblakoSecondaryTextColor();
        cell.textLabel.text = _request ? OblakoL(@"loading-tracks") :
            (_error ? OblakoL(@"retry") : (_hasMore ? OblakoL(@"more") : OblakoL(@"no-public-tracks")));
        cell.detailTextLabel.text = _request ? nil : OblakoErrorText(_error);
        if (actionable)
            cell.accessibilityTraits |= UIAccessibilityTraitButton;
    }
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index
{
    [table deselectRowAtIndexPath:index animated:YES];
    if ((NSUInteger)index.row < [_tracks count])
        [_browserDelegate openOblakoPlaylist:_tracks atIndex:(NSUInteger)index.row];
    else if (!_request && (_error || _hasMore))
        [self loadTracks];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    if ([self isMovingFromParentViewController]) {
        [_request cancel];
        [_request release];
        _request = nil;
    }
}

- (void)dealloc
{
    [_request cancel];
    [_request release];
    [_url release];
    [_tracks release];
    [_error release];
    [super dealloc];
}
@end

@interface SCSearchController : UITableViewController <UISearchBarDelegate>
@property (nonatomic, assign) id<OblakoLibraryDelegate> browserDelegate;
@end

@implementation SCSearchController {
    OblakoSearchCategory _category;
    NSArray *_results[OblakoSearchCategoryCount];
    NSOperation *_searches[OblakoSearchCategoryCount];
    NSError *_errors[OblakoSearchCategoryCount];
    NSOperation *_moreSearches[OblakoSearchCategoryCount];
    NSError *_moreErrors[OblakoSearchCategoryCount];
    NSUInteger _offsets[OblakoSearchCategoryCount];
    BOOL _exhausted[OblakoSearchCategoryCount];
    NSString *_encodedQuery, *_submittedQuery;
    NSString *_status;
    UISearchBar *_query;
    UISegmentedControl *_filters;
    UIActivityIndicatorView *_activity;
    NSCache *_thumbnails;
    NSMutableDictionary *_thumbnailRequests;
    NSMutableSet *_missingThumbnails;
    NSUInteger _thumbnailGeneration;
}
@synthesize browserDelegate = _browserDelegate;

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"soundwisp";
    OblakoStyleTable(self.tableView);
    self.navigationItem.rightBarButtonItem = [[[UIBarButtonItem alloc] initWithTitle:OblakoL(@"settings")
        style:UIBarButtonItemStyleBordered target:self action:@selector(openSettings)] autorelease];
    _activity = [[[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite] autorelease];
    self.navigationItem.leftBarButtonItem = [[[UIBarButtonItem alloc] initWithCustomView:_activity] autorelease];
    if (!_thumbnails) {
        _thumbnails = [[NSCache alloc] init];
        _thumbnails.totalCostLimit = 1024 * 1024;
        _thumbnailRequests = [[NSMutableDictionary alloc] init];
        _missingThumbnails = [[NSMutableSet alloc] init];
    }
    CGFloat width = self.tableView.bounds.size.width;
    UIView *header = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 87)] autorelease];
    header.backgroundColor = OblakoBackgroundColor();
    _query = [[[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, width, 44)] autorelease];
    _query.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _query.text = _submittedQuery;
    _query.autocorrectionType = UITextAutocorrectionTypeNo;
    _query.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _query.delegate = self;
    [header addSubview:_query];
    _filters = [[[UISegmentedControl alloc] initWithItems:@[CategoryTitle(OblakoSearchAll),
        CategoryTitle(OblakoSearchTracks), CategoryTitle(OblakoSearchProfiles), CategoryTitle(OblakoSearchPlaylists)]] autorelease];
    _filters.frame = CGRectMake(8, 48, width - 16, 33);
    _filters.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _filters.segmentedControlStyle = UISegmentedControlStyleBar;
    [_filters setTitleTextAttributes:@{UITextAttributeFont: [UIFont boldSystemFontOfSize:12]}
        forState:UIControlStateNormal];
    _filters.selectedSegmentIndex = _category;
    [_filters addTarget:self action:@selector(changeFilter) forControlEvents:UIControlEventValueChanged];
    [header addSubview:_filters];
    self.tableView.tableHeaderView = header;
    [self reloadRows];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    OblakoStyleTable(self.tableView);
    self.navigationItem.rightBarButtonItem.title = OblakoL(@"settings");
    _query.placeholder = OblakoL(@"search-placeholder");
    _filters.accessibilityLabel = OblakoL(@"search-category");
    for (NSInteger i = 0; i < OblakoSearchCategoryCount; ++i)
        [_filters setTitle:CategoryTitle((OblakoSearchCategory)i) forSegmentAtIndex:i];
    BOOL light = OblakoLightTheme();
    self.tableView.tableHeaderView.backgroundColor = OblakoBackgroundColor();
    _query.barStyle = light ? UIBarStyleDefault : UIBarStyleBlack;
    _query.tintColor = light ? OblakoBackgroundColor() : OblakoSurfaceColor();
    _filters.tintColor = light ? OblakoAccentColor() : OblakoSurfaceColor();
    _activity.activityIndicatorViewStyle = light ? UIActivityIndicatorViewStyleGray : UIActivityIndicatorViewStyleWhite;
    [self reloadKeepingPosition];
}

- (OblakoSearchCategory)categoryForSection:(NSInteger)section
{
    return _category == OblakoSearchAll ? (OblakoSearchCategory)(section + 1) : _category;
}

- (NSDictionary *)entryAt:(NSIndexPath *)index
{
    NSArray *rows = _results[[self categoryForSection:index.section]];
    return (NSUInteger)index.row < [rows count] ? [rows objectAtIndex:index.row] : nil;
}

- (BOOL)showsMoreForCategory:(OblakoSearchCategory)category
{
    return _encodedQuery && [_results[category] count] && !_exhausted[category];
}

- (void)reloadRows
{
    if (![self isViewLoaded])
        return;
    BOOL loading = NO, loadingMore = NO;
    NSUInteger count = 0;
    NSError *error = nil;
    for (NSInteger section = 0; section < [self numberOfSectionsInTableView:self.tableView]; section++) {
        OblakoSearchCategory category = [self categoryForSection:section];
        loading |= _searches[category] != nil;
        loadingMore |= _moreSearches[category] != nil;
        count += [_results[category] count];
        if (_errors[category])
            error = _errors[category];
    }
    if (loading || loadingMore)
        [_activity startAnimating];
    else
        [_activity stopAnimating];
    NSString *message = OblakoL(_status);
    if (loading)
        message = OblakoL(@"searching");
    else if (error)
        message = count ? OblakoL(@"partial-results") : OblakoErrorText(error);
    else if (!count && !message)
        message = _encodedQuery ? OblakoL(@"no-results") : OblakoL(@"search-idle");
    UILabel *label = [[[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 72)] autorelease];
    label.backgroundColor = OblakoBackgroundColor();
    label.textColor = OblakoSecondaryTextColor();
    label.textAlignment = OblakoTextCenter;
    label.font = [UIFont systemFontOfSize:14];
    label.numberOfLines = 0;
    label.text = message;
    self.tableView.tableFooterView = message ? label : [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    [self.tableView reloadData];
}

- (void)reloadKeepingPosition
{
    if (![self isViewLoaded])
        return;
    UITableView *table = self.tableView;
    NSArray *visible = [table indexPathsForVisibleRows];
    NSIndexPath *first = [visible count] ? [visible objectAtIndex:0] : nil;
    CGFloat offset = first ? table.contentOffset.y - [table rectForRowAtIndexPath:first].origin.y : 0;
    BOOL restore = first && table.contentOffset.y > table.tableHeaderView.bounds.size.height;
    [self reloadRows];
    if (restore && [self entryAt:first]) {
        [table layoutIfNeeded];
        CGFloat bottom = MAX(0, table.contentSize.height - table.bounds.size.height);
        CGFloat position = [table rectForRowAtIndexPath:first].origin.y + offset;
        [table setContentOffset:CGPointMake(0, MIN(bottom, MAX(0, position)))];
    }
}

- (void)startCategory:(OblakoSearchCategory)category
{
    if (!_encodedQuery || _searches[category] || _results[category])
        return;
    [_errors[category] release];
    _errors[category] = nil;
    _searches[category] = [OblakoSearchResults(_encodedQuery, category, ^(NSOperation *operation, NSArray *entries, NSError *error) {
        if (operation != _searches[category])
            return;
        [_searches[category] release];
        _searches[category] = nil;
        _results[category] = error ? nil : [entries copy];
        _offsets[category] = [_results[category] count];
        _errors[category] = [error copy];
        if (_category == OblakoSearchAll || _category == category)
            [self reloadKeepingPosition];
    }) retain];
}

- (void)loadMoreInCategory:(OblakoSearchCategory)category
{
    if (![self showsMoreForCategory:category] || _moreSearches[category])
        return;
    [_moreErrors[category] release];
    _moreErrors[category] = nil;
    _moreSearches[category] = [OblakoSearchMore(_encodedQuery, category, _offsets[category], _results[category],
        ^(NSOperation *operation, NSArray *entries, NSUInteger nextOffset, BOOL hasMore, NSError *error) {
            if (operation != _moreSearches[category])
                return;
            [_moreSearches[category] release];
            _moreSearches[category] = nil;
            _offsets[category] = nextOffset;
            _exhausted[category] = !hasMore;
            _moreErrors[category] = [error copy];
            if ([entries count]) {
                NSArray *combined = [_results[category] arrayByAddingObjectsFromArray:entries];
                [_results[category] release];
                _results[category] = [combined retain];
            }
            if (_category == OblakoSearchAll || _category == category)
                [self reloadKeepingPosition];
        }) retain];
    [self reloadKeepingPosition];
}

- (void)searchVisibleCategories
{
    for (NSInteger section = 0; section < [self numberOfSectionsInTableView:self.tableView]; section++)
        [self startCategory:[self categoryForSection:section]];
    [self reloadRows];
}

- (void)changeFilter
{
    _category = (OblakoSearchCategory)_filters.selectedSegmentIndex;
    [_query resignFirstResponder];
    [self cancelThumbnailRequests];
    [self searchVisibleCategories];
    [self.tableView setContentOffset:CGPointZero];
}

- (void)cancelThumbnailRequests
{
    _thumbnailGeneration++;
    for (NSOperation *operation in [_thumbnailRequests allValues])
        [operation cancel];
    [_thumbnailRequests removeAllObjects];
}

- (void)clearSearch
{
    for (OblakoSearchCategory category = OblakoSearchTracks; category < OblakoSearchCategoryCount; category++) {
        [_searches[category] cancel];
        [_searches[category] release];
        _searches[category] = nil;
        [_results[category] release];
        _results[category] = nil;
        [_errors[category] release];
        _errors[category] = nil;
        [_moreSearches[category] cancel];
        [_moreSearches[category] release];
        _moreSearches[category] = nil;
        [_moreErrors[category] release];
        _moreErrors[category] = nil;
        _offsets[category] = 0;
        _exhausted[category] = NO;
    }
    [_encodedQuery release];
    _encodedQuery = nil;
    _status = nil;
    [self cancelThumbnailRequests];
    [_missingThumbnails removeAllObjects];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar
{
    NSString *query = [searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![query length])
        return;
    [searchBar resignFirstResponder];
    [self clearSearch];
    [_submittedQuery release];
    _submittedQuery = [query copy];
    [self.tableView setContentOffset:CGPointZero];
    NSString *candidate = [query hasPrefix:@"soundcloud.com/"] ?
        [@"https://" stringByAppendingString:query] : query;
    NSURL *track = OblakoPublicTrackURL([NSURL URLWithString:candidate]);
    if (track) {
        NSString *title = [[track lastPathComponent] stringByReplacingOccurrencesOfString:@"-" withString:@" "];
        _results[OblakoSearchTracks] = [@[@{@"url": [track absoluteString], @"title": title}] retain];
        _category = OblakoSearchTracks;
        _filters.selectedSegmentIndex = _category;
        [self reloadRows];
        [self.browserDelegate openOblakoPlaylist:_results[OblakoSearchTracks] atIndex:0];
        return;
    }
    if ([candidate rangeOfString:@"://"].location != NSNotFound) {
        _status = @"public-track-required";
        [self reloadRows];
        return;
    }
    NSString *escaped = EscapeQuery(query);
    if (![escaped length] || [escaped length] > 3500) {
        _status = @"query-too-long";
        [self reloadRows];
        return;
    }
    _encodedQuery = [escaped copy];
    [self searchVisibleCategories];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table
{
    (void)table;
    return _category == OblakoSearchAll ? 3 : 1;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section
{
    (void)table;
    OblakoSearchCategory category = [self categoryForSection:section];
    return (NSInteger)[_results[category] count] + [self showsMoreForCategory:category];
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section
{
    return _category == OblakoSearchAll && [self tableView:table numberOfRowsInSection:section] ? 27 : 0;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section
{
    CGFloat height = [self tableView:table heightForHeaderInSection:section];
    if (!height)
        return nil;
    UIView *header = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, table.bounds.size.width, height)] autorelease];
    header.backgroundColor = OblakoBackgroundColor();
    UILabel *label = [[[UILabel alloc] initWithFrame:CGRectMake(11, 0, header.bounds.size.width - 22, height)] autorelease];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.backgroundColor = [UIColor clearColor];
    label.textColor = OblakoAccentColor();
    label.font = [UIFont boldSystemFontOfSize:13];
    label.text = CategoryTitle([self categoryForSection:section]);
    [header addSubview:label];
    return header;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index
{
    OblakoSearchCategory category = [self categoryForSection:index.section];
    NSDictionary *entry = [self entryAt:index];
    if (!entry) {
        UITableViewCell *action = [table dequeueReusableCellWithIdentifier:@"SearchMore"];
        if (!action) {
            action = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"SearchMore"] autorelease];
            action.textLabel.font = [UIFont boldSystemFontOfSize:15];
            action.accessibilityTraits |= UIAccessibilityTraitButton;
        }
        OblakoStyleCell(action);
        action.accessoryView = nil;
        action.textLabel.textColor = OblakoAccentColor();
        BOOL loading = _moreSearches[category] != nil;
        action.selectionStyle = loading ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleGray;
        action.textLabel.text = loading ? OblakoL(@"loading") : OblakoL(@"more");
        action.detailTextLabel.text = OblakoErrorText(_moreErrors[category]);
        action.accessibilityHint = CategoryTitle(category);
        return action;
    }
    SCSearchCell *cell = (SCSearchCell *)[table dequeueReusableCellWithIdentifier:@"SearchResult"];
    if (!cell)
        cell = [[[SCSearchCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"SearchResult"] autorelease];
    OblakoStyleCell(cell);
    cell.cover.backgroundColor = OblakoPlaceholderColor();
    cell.textLabel.text = [entry objectForKey:@"title"];
    BOOL track = [self categoryForSection:index.section] == OblakoSearchTracks;
    NSString *detail = track ? OblakoArtistForTrack(entry) : [entry objectForKey:@"subtitle"];
    cell.detailTextLabel.text = [detail length] ? detail : (track ? nil : @"SoundCloud");
    cell.accessibilityHint = track ? nil : OblakoL(@"opens-track-list");
    cell.artworkKey = [entry objectForKey:@"artwork"];
    cell.cover.image = cell.artworkKey ? [_thumbnails objectForKey:cell.artworkKey] : nil;
    return cell;
}

- (void)finishThumbnail:(CGImageRef)image forKey:(NSString *)key generation:(NSUInteger)generation
{
    if (generation == _thumbnailGeneration) {
        [_thumbnailRequests removeObjectForKey:key];
        if (image) {
            UIImage *thumbnail = [UIImage imageWithCGImage:image];
            [_thumbnails setObject:thumbnail forKey:key cost:CGImageGetBytesPerRow(image) * CGImageGetHeight(image)];
            if ([self isViewLoaded]) {
                for (UITableViewCell *visible in [self.tableView visibleCells]) {
                    if (![visible isKindOfClass:[SCSearchCell class]])
                        continue;
                    SCSearchCell *cell = (SCSearchCell *)visible;
                    if ([cell.artworkKey isEqualToString:key])
                        cell.cover.image = thumbnail;
                }
            }
        } else {
            [_missingThumbnails addObject:key];
        }
    }
    if (image)
        CGImageRelease(image);
}

- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)tableCell forRowAtIndexPath:(NSIndexPath *)index
{
    (void)table;
    (void)index;
    if (![tableCell isKindOfClass:[SCSearchCell class]])
        return;
    SCSearchCell *cell = (SCSearchCell *)tableCell;
    NSString *key = cell.artworkKey;
    if (!key || cell.cover.image || [_thumbnailRequests objectForKey:key] || [_missingThumbnails containsObject:key])
        return;
    NSUInteger generation = _thumbnailGeneration;
    NSOperation *operation = OblakoFetchSearchThumbnail([NSURL URLWithString:key], ^(NSData *data) {
        if (generation != _thumbnailGeneration)
            return;
        if (!data) {
            [self finishThumbnail:NULL forKey:key generation:generation];
            return;
        }
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            @autoreleasepool {
                CGImageRef image = OblakoCreateArtworkThumbnail(data, 88);
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self finishThumbnail:image forKey:key generation:generation];
                });
            }
        });
    });
    if (operation)
        [_thumbnailRequests setObject:operation forKey:key];
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index
{
    [table deselectRowAtIndexPath:index animated:YES];
    [_query resignFirstResponder];
    OblakoSearchCategory category = [self categoryForSection:index.section];
    NSDictionary *entry = [self entryAt:index];
    if (!entry) {
        [self loadMoreInCategory:category];
    } else if (category == OblakoSearchTracks) {
        [self.browserDelegate openOblakoPlaylist:_results[category] atIndex:(NSUInteger)index.row];
    } else {
        SCCollectionController *collection = [[[SCCollectionController alloc] initWithEntry:entry
            category:category delegate:self.browserDelegate] autorelease];
        [self.navigationController pushViewController:collection animated:YES];
    }
}

- (void)openSettings
{
    [_query resignFirstResponder];
    [self.navigationController pushViewController:OblakoSettings(self.browserDelegate) animated:YES];
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    [_thumbnails removeAllObjects];
}

- (void)viewDidUnload
{
    [super viewDidUnload];
    _query = nil;
    _filters = nil;
    _activity = nil;
}

- (void)dealloc
{
    [self clearSearch];
    [_submittedQuery release];
    [_thumbnails release];
    [_thumbnailRequests release];
    [_missingThumbnails release];
    [super dealloc];
}
@end

static UIImage *TabIcon(NSUInteger item, UIColor *color)
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(26, 26), NO, 0);
    [color setStroke];
    UIBezierPath *path = [UIBezierPath bezierPath];
    path.lineWidth = 2.4;
    path.lineCapStyle = kCGLineCapRound;
    if (item == 3) {
        [path moveToPoint:CGPointMake(13, 3)];
        [path addLineToPoint:CGPointMake(13, 16)];
        [path moveToPoint:CGPointMake(7, 11)];
        [path addLineToPoint:CGPointMake(13, 17)];
        [path addLineToPoint:CGPointMake(19, 11)];
        [path moveToPoint:CGPointMake(5, 22)];
        [path addLineToPoint:CGPointMake(21, 22)];
    } else if (item == 2) {
        [path moveToPoint:CGPointMake(9, 5)];
        [path addLineToPoint:CGPointMake(21, 13)];
        [path addLineToPoint:CGPointMake(9, 21)];
        [path closePath];
    } else if (item == 1) {
        for (NSUInteger row = 0; row < 3; row++) {
            CGFloat y = 6 + 7 * row;
            [path moveToPoint:CGPointMake(3, y)];
            [path addLineToPoint:CGPointMake(22 - 4 * row, y)];
        }
    } else {
        [path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 14, 14)]];
        [path moveToPoint:CGPointMake(15, 15)];
        [path addLineToPoint:CGPointMake(23, 23)];
    }
    [path stroke];
    UIImage *icon = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return icon;
}

void OblakoLocalizeTabs(UITabBarController *tabs)
{
    NSArray *keys = @[@"search", @"playlists", @"player", @"offline"];
    for (UIViewController *controller in tabs.viewControllers)
        controller.tabBarItem.title = OblakoL([keys objectAtIndex:controller.tabBarItem.tag]);
}

void OblakoStyleTabs(UITabBarController *tabs)
{
    BOOL light = OblakoLightTheme();
    tabs.tabBar.tintColor = OblakoSurfaceColor();
    tabs.tabBar.selectedImageTintColor = OblakoAccentColor();
    tabs.tabBar.backgroundImage = light ? OblakoFlatColorImage(OblakoSurfaceColor()) : nil;
    tabs.tabBar.selectionIndicatorImage = light ?
        OblakoFlatColorImage([UIColor colorWithRed:0.99 green:0.93 blue:0.89 alpha:1]) : nil;
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 70000
    if (@available(iOS 7.0, *)) {
        tabs.tabBar.translucent = NO;
        tabs.tabBar.tintColor = OblakoAccentColor();
        tabs.tabBar.barTintColor = OblakoSurfaceColor();
    }
#endif
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 130000
    if (@available(iOS 13.0, *)) {
        UITabBarAppearance *appearance = [[[UITabBarAppearance alloc] init] autorelease];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = OblakoSurfaceColor();
        for (UITabBarItemAppearance *item in @[appearance.stackedLayoutAppearance,
                appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance]) {
            item.normal.titleTextAttributes = @{NSForegroundColorAttributeName: OblakoSecondaryTextColor()};
            item.selected.titleTextAttributes = @{NSForegroundColorAttributeName: OblakoAccentColor()};
        }
        tabs.tabBar.standardAppearance = appearance;
        if (@available(iOS 15.0, *))
            tabs.tabBar.scrollEdgeAppearance = appearance;
    }
#endif
    for (UINavigationController *navigation in tabs.viewControllers) {
        OblakoStyleNavigation(navigation);
        UITabBarItem *item = navigation.tabBarItem;
        UIImage *normal = TabIcon(item.tag, OblakoSecondaryTextColor());
        UIImage *selected = TabIcon(item.tag, OblakoAccentColor());
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 70000
        if (@available(iOS 7.0, *)) {
            item.image = [normal imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
            item.selectedImage = [selected imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
        } else
#endif
            [item setFinishedSelectedImage:selected withFinishedUnselectedImage:normal];
        [item setTitleTextAttributes:@{UITextAttributeTextColor: OblakoSecondaryTextColor(),
            UITextAttributeTextShadowColor: [UIColor clearColor]} forState:UIControlStateNormal];
        [item setTitleTextAttributes:@{UITextAttributeTextColor: OblakoAccentColor(),
            UITextAttributeTextShadowColor: [UIColor clearColor]} forState:UIControlStateSelected];
    }
}

UITabBarController *OblakoTabs(id<OblakoLibraryDelegate> delegate, UIViewController *player)
{
    SCSearchController *root = [[[SCSearchController alloc] init] autorelease];
    root.browserDelegate = delegate;
    UINavigationController *search = [[[UINavigationController alloc] initWithRootViewController:root] autorelease];
    UINavigationController *playlists = [[[UINavigationController alloc]
        initWithRootViewController:OblakoPlaylists(delegate)] autorelease];
    search.tabBarItem = [[[UITabBarItem alloc] initWithTitle:nil image:nil tag:0] autorelease];
    playlists.tabBarItem = [[[UITabBarItem alloc] initWithTitle:nil image:nil tag:1] autorelease];
    UINavigationController *nowPlaying = [[[UINavigationController alloc] initWithRootViewController:player] autorelease];
    nowPlaying.tabBarItem = [[[UITabBarItem alloc] initWithTitle:nil image:nil tag:2] autorelease];
    UINavigationController *offline = [[[UINavigationController alloc]
        initWithRootViewController:OblakoOfflineLibrary(delegate)] autorelease];
    offline.tabBarItem = [[[UITabBarItem alloc] initWithTitle:nil image:nil tag:3] autorelease];
    UITabBarController *tabs = [[[UITabBarController alloc] init] autorelease];
    tabs.viewControllers = [NSArray arrayWithObjects:search, playlists, offline, nowPlaying, nil];
    OblakoLocalizeTabs(tabs);
    OblakoStyleTabs(tabs);
    return tabs;
}

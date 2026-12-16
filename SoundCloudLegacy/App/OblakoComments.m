// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoLocalization.h"
#import "OblakoComments.h"
#import "OblakoNetwork.h"
#import "OblakoPlaylists.h"
#include <libxml/HTMLparser.h>
#include <libxml/xpath.h>
#include <math.h>

NSString *const OblakoCommentsKey = @"soundwisp.comments";
NSString *const OblakoCommentPageUpdated = @"soundwisp.commentPageUpdated";

static NSDictionary *Map(id value)
{
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static NSArray *List(id value)
{
    return [value isKindOfClass:[NSArray class]] ? value : nil;
}

static NSString *Text(id value)
{
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSDictionary *PageProperties(NSData *html)
{
    if (![html length])
        return nil;
    htmlDocPtr document = htmlReadMemory([html bytes], (int)[html length], NULL, "UTF-8",
        HTML_PARSE_NONET | HTML_PARSE_NOERROR | HTML_PARSE_NOWARNING | HTML_PARSE_COMPACT);
    if (!document)
        return nil;
    xmlXPathContextPtr xpath = xmlXPathNewContext(document);
    xmlXPathObjectPtr result = xpath ? xmlXPathEvalExpression(
        BAD_CAST "//script[@id='__NEXT_DATA__'][@type='application/json']/text()", xpath) : NULL;
    xmlNodeSetPtr hits = result ? result->nodesetval : NULL;
    NSDictionary *properties = nil;
    if (hits && hits->nodeNr == 1) {
        xmlChar *json = xmlNodeGetContent(hits->nodeTab[0]);
        if (json) {
            NSData *data = [NSData dataWithBytes:json length:xmlStrlen(json)];
            id value = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            properties = Map([Map([Map(value) objectForKey:@"props"]) objectForKey:@"pageProps"]);
            xmlFree(json);
        }
    }
    if (result)
        xmlXPathFreeObject(result);
    if (xpath)
        xmlXPathFreeContext(xpath);
    xmlFreeDoc(document);
    return properties;
}

static NSDictionary *EntityData(NSDictionary *entities, NSString *kind, NSString *key)
{
    if (!key)
        return nil;
    NSDictionary *byKey = Map([entities objectForKey:kind]);
    return Map([Map([byKey objectForKey:key]) objectForKey:@"data"]);
}

static NSString *CommentAuthor(NSDictionary *comment, NSDictionary *entities)
{
    id reference = [comment objectForKey:@"user"];
    NSString *name = Text([Map(reference) objectForKey:@"username"]);
    if ([name length])
        return name;
    NSString *key = Text(reference) ?: Text([comment objectForKey:@"user_urn"]);
    id userID = [comment objectForKey:@"user_id"];
    if (!key && [userID isKindOfClass:[NSNumber class]])
        key = [NSString stringWithFormat:@"soundcloud:users:%@", userID];
    return Text([EntityData(entities, @"users", key) objectForKey:@"username"]);
}

static NSArray *ReadComments(NSData *html, NSURL *url)
{
    NSDictionary *page = PageProperties(html);
    NSString *trackKey = Text([page objectForKey:@"trackUrn"]);
    NSDictionary *entities = Map([Map([page objectForKey:@"initialStoreState"]) objectForKey:@"entities"]);
    NSDictionary *track = EntityData(entities, @"tracks", trackKey);
    NSString *address = Text([track objectForKey:@"permalink_url"]);
    if (!address || ![OblakoPublicTrackURL([NSURL URLWithString:address]) isEqual:url] ||
        ![Text([track objectForKey:@"sharing"]) isEqualToString:@"public"])
        return nil;
    NSDictionary *collection = EntityData(entities, @"commentsCollections", trackKey);
    NSArray *keys = List([collection objectForKey:@"collection"]);
    if (!keys && [[track objectForKey:@"comment_count"] isEqual:@0])
        return @[];
    if (!keys)
        return nil;
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id value in keys) {
        NSString *key = Text(value);
        if (!key || [seen containsObject:key])
            continue;
        [seen addObject:key];
        NSDictionary *comment = EntityData(entities, @"comments", key);
        if (![[comment objectForKey:@"track_id"] isEqual:[track objectForKey:@"id"]])
            continue;
        NSString *body = Text([comment objectForKey:@"body"]);
        if (![[body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length])
            continue;
        id timestamp = [comment objectForKey:@"timestamp"];
        double ms = [timestamp isKindOfClass:[NSNumber class]] &&
            CFGetTypeID((CFTypeRef)timestamp) != CFBooleanGetTypeID() ? [timestamp doubleValue] : NAN;
        NSMutableDictionary *row = [NSMutableDictionary dictionaryWithObject:body forKey:@"body"];
        NSString *author = CommentAuthor(comment, entities);
        if ([author length])
            [row setObject:author forKey:@"author"];
        if (isfinite(ms) && ms >= 0 && ms < 360000000)
            [row setObject:@(ms) forKey:@"time"];
        [rows addObject:row];
        if ([rows count] == 30)
            break;
    }
    return rows;
}

@implementation OblakoCommentPage {
    NSURL *_track;
    NSArray *_rows;
    BOOL _loading;
}
@synthesize track = _track, rows = _rows, loading = _loading;

- (id)initWithTrack:(NSURL *)track
{
    self = [super init];
    if (self)
        _track = [track copy];
    return self;
}

- (void)load
{
    if (_loading || _rows)
        return;
    _loading = YES;
    OblakoFetchCommentPage(_track, ^(NSData *data) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            @autoreleasepool {
                NSArray *rows = ReadComments(data, _track);
                dispatch_async(dispatch_get_main_queue(), ^{
                    _loading = NO;
                    _rows = [rows copy];
                    OblakoNetworkLog([NSString stringWithFormat:OblakoL(@"log-comment-result"),
                        rows ? OblakoL(@"log-html-parsed") : OblakoL(@"log-html-unavailable"), (unsigned long)[rows count]]);
                    [[NSNotificationCenter defaultCenter] postNotificationName:OblakoCommentPageUpdated object:self];
                });
            }
        });
    });
}

- (void)dealloc
{
    [_track release];
    [_rows release];
    [super dealloc];
}
@end

@interface OblakoCommentsController : UITableViewController
- (id)initWithPage:(OblakoCommentPage *)page seek:(BOOL (^)(double))seek;
@end

@implementation OblakoCommentsController {
    OblakoCommentPage *_page;
    BOOL (^_seek)(double);
}

- (id)initWithPage:(OblakoCommentPage *)page seek:(BOOL (^)(double))seek
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _page = [page retain];
        _seek = [seek copy];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(pageUpdated:)
            name:OblakoCommentPageUpdated object:page];
    }
    return self;
}

- (void)setStatus:(NSString *)status
{
    UILabel *label = [[[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 72)] autorelease];
    label.backgroundColor = OblakoBackgroundColor();
    label.textColor = OblakoSecondaryTextColor();
    label.textAlignment = UITextAlignmentCenter;
    label.font = [UIFont systemFontOfSize:14];
    label.numberOfLines = 0;
    label.text = status;
    self.tableView.tableFooterView = status ? label : [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    self.title = OblakoL(@"comments");
    OblakoStyleTable(self.tableView);
    [_page load];
    [self pageUpdated:nil];
}

- (void)pageUpdated:(NSNotification *)note
{
    (void)note;
    if (![self isViewLoaded])
        return;
    NSArray *rows = _page.rows;
    [self setStatus:_page.loading ? OblakoL(@"comments-loading") :
        (!rows ? OblakoL(@"comments-load-error") : ([rows count] ? nil : OblakoL(@"comments-empty")))];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section
{
    (void)table;
    (void)section;
    return (NSInteger)[_page.rows count];
}

- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)index
{
    NSString *body = [[_page.rows objectAtIndex:index.row] objectForKey:@"body"];
    CGSize size = [body sizeWithFont:[UIFont systemFontOfSize:15]
        constrainedToSize:CGSizeMake(MAX(80, table.bounds.size.width - 55), 132)
        lineBreakMode:UILineBreakModeWordWrap];
    return MAX(58, ceil(size.height) + 32);
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index
{
    NSDictionary *row = [_page.rows objectAtIndex:index.row];
    NSNumber *time = [row objectForKey:@"time"];
    NSString *reuse = time ? @"TimedComment" : @"Comment";
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:reuse];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuse] autorelease];
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.textLabel.numberOfLines = 7;
        cell.textLabel.lineBreakMode = UILineBreakModeWordWrap;
    }
    OblakoStyleCell(cell);
    if (!time) {
        cell.accessoryView = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    cell.textLabel.text = [row objectForKey:@"body"];
    if (time) {
        unsigned long seconds = (unsigned long)([time doubleValue] / 1000);
        cell.detailTextLabel.textColor = OblakoAccentColor();
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu:%02lu", seconds / 60, seconds % 60];
    }
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index
{
    [table deselectRowAtIndexPath:index animated:YES];
    NSNumber *time = [[_page.rows objectAtIndex:index.row] objectForKey:@"time"];
    if (!time)
        return;
    if (_seek([time doubleValue] / 1000)) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:OblakoL(@"seek-unavailable")
            message:OblakoL(@"seek-unavailable-detail") delegate:nil
            cancelButtonTitle:OblakoL(@"close") otherButtonTitles:nil] autorelease];
        [alert show];
    }
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_page release];
    [_seek release];
    [super dealloc];
}
@end

UIViewController *OblakoComments(OblakoCommentPage *page, BOOL (^seek)(double))
{
    return [[[OblakoCommentsController alloc] initWithPage:page seek:seek] autorelease];
}

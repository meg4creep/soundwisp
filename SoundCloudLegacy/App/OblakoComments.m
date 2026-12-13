// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoComments.h"
#import "OblakoNetwork.h"
#import "OblakoPlaylists.h"
#include <libxml/HTMLparser.h>
#include <libxml/xpath.h>
#include <math.h>

NSString *const OblakoCommentsKey = @"soundwisp.comments";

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
        NSString *body = [Text([comment objectForKey:@"body"]) stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![body length])
            continue;
        if ([body length] > 420)
            body = [body substringWithRange:[body rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 420)]];
        id timestamp = [comment objectForKey:@"timestamp"];
        double ms = [timestamp isKindOfClass:[NSNumber class]] &&
            CFGetTypeID((CFTypeRef)timestamp) != CFBooleanGetTypeID() ? [timestamp doubleValue] : NAN;
        NSMutableDictionary *row = [NSMutableDictionary dictionaryWithObject:body forKey:@"body"];
        if (isfinite(ms) && ms >= 0 && ms < 360000000)
            [row setObject:@(ms) forKey:@"time"];
        [rows addObject:row];
        if ([rows count] == 30)
            break;
    }
    return rows;
}

@interface OblakoCommentsController : UITableViewController
- (id)initWithTrack:(NSURL *)track seek:(BOOL (^)(double))seek;
@end

@implementation OblakoCommentsController {
    NSURL *_track;
    NSArray *_rows;
    BOOL (^_seek)(double);
    BOOL _loading;
}

- (id)initWithTrack:(NSURL *)track seek:(BOOL (^)(double))seek
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _track = [track copy];
        _seek = [seek copy];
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

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Комментарии";
    OblakoStyleTable(self.tableView);
    if (_rows) {
        [self setStatus:[_rows count] ? nil : @"Комментариев пока нет."];
        return;
    }
    [self setStatus:@"Загружаем комментарии…"];
    if (_loading)
        return;
    _loading = YES;
    OblakoFetchCommentPage(_track, ^(NSData *data) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            @autoreleasepool {
                NSArray *rows = ReadComments(data, _track);
                dispatch_async(dispatch_get_main_queue(), ^{
                    _loading = NO;
                    [_rows release];
                    _rows = [rows copy];
                    OblakoNetworkLog([NSString stringWithFormat:@"Комментарии · %@ · строк %lu",
                        rows ? @"HTML распознан" : @"HTML недоступен", (unsigned long)[rows count]]);
                    if ([self isViewLoaded]) {
                        [self setStatus:!rows ? @"Не удалось загрузить комментарии." :
                            ([rows count] ? nil : @"Комментариев пока нет.")];
                        [self.tableView reloadData];
                    }
                });
            }
        });
    });
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    OblakoStyleTable(self.tableView);
    UIView *footer = self.tableView.tableFooterView;
    if ([footer isKindOfClass:[UILabel class]]) {
        footer.backgroundColor = OblakoBackgroundColor();
        [(UILabel *)footer setTextColor:OblakoSecondaryTextColor()];
    }
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section
{
    (void)table;
    (void)section;
    return (NSInteger)[_rows count];
}

- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)index
{
    NSString *body = [[_rows objectAtIndex:index.row] objectForKey:@"body"];
    CGSize size = [body sizeWithFont:[UIFont systemFontOfSize:15]
        constrainedToSize:CGSizeMake(MAX(80, table.bounds.size.width - 55), 132)
        lineBreakMode:UILineBreakModeWordWrap];
    return MAX(58, ceil(size.height) + 32);
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index
{
    NSDictionary *row = [_rows objectAtIndex:index.row];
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
    NSNumber *time = [[_rows objectAtIndex:index.row] objectForKey:@"time"];
    if (!time)
        return;
    if (_seek([time doubleValue] / 1000)) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:@"Позиция пока недоступна"
            message:@"Дождитесь загрузки звука или выберите другой таймкод." delegate:nil
            cancelButtonTitle:@"Закрыть" otherButtonTitles:nil] autorelease];
        [alert show];
    }
}

- (void)dealloc
{
    [_track release];
    [_rows release];
    [_seek release];
    [super dealloc];
}
@end

UIViewController *OblakoComments(NSURL *track, BOOL (^seek)(double))
{
    return [[[OblakoCommentsController alloc] initWithTrack:track seek:seek] autorelease];
}

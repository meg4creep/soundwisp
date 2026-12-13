// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoSettings.h"
#import "OblakoComments.h"
#import "OblakoNetwork.h"
#import "OblakoPlaylists.h"
#import "OblakoPreferences.h"

static UITableViewCell *SettingsCell(NSString *title, NSString *detail)
{
    UITableViewCell *cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil] autorelease];
    OblakoStyleCell(cell);
    cell.textLabel.text = title;
    cell.detailTextLabel.text = detail;
    return cell;
}

static UILabel *SettingsLabel(CGFloat width, CGFloat height, NSString *text)
{
    UILabel *label = [[[UILabel alloc] initWithFrame:CGRectMake(0, 0, width, height)] autorelease];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.textAlignment = UITextAlignmentCenter;
    label.backgroundColor = OblakoBackgroundColor();
    label.textColor = OblakoSecondaryTextColor();
    label.font = [UIFont systemFontOfSize:13];
    label.numberOfLines = 0;
    label.text = text;
    return label;
}

@interface SCAudioModeController : UITableViewController
@end

@implementation SCAudioModeController

static const OblakoAudioMode AudioModes[] = {OblakoAudioSpeed, OblakoAudioBalanced, OblakoAudioQuality};

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Качество звука";
    OblakoStyleTable(self.tableView);
    self.tableView.tableFooterView = SettingsLabel(MAX(0, self.tableView.bounds.size.width - 32), 88,
        @"Настройка применяется к следующим трекам.\nБитрейт можно выбрать, когда SoundCloud отдаёт несколько совместимых вариантов.");
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section
{
    (void)table;
    (void)section;
    return sizeof AudioModes / sizeof AudioModes[0];
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index
{
    (void)table;
    NSArray *details = @[@"Меньший битрейт и быстрый старт", @"Автоматический выбор", @"Наибольший доступный битрейт"];
    OblakoAudioMode mode = AudioModes[index.row];
    UITableViewCell *cell = SettingsCell(OblakoAudioModeTitle(mode), [details objectAtIndex:index.row]);
    cell.accessoryView = nil;
    if (mode == OblakoPreferredAudioMode()) {
        UILabel *check = SettingsLabel(25, 25, @"✓");
        check.backgroundColor = [UIColor clearColor];
        check.textColor = OblakoAccentColor();
        check.font = [UIFont boldSystemFontOfSize:19];
        cell.accessoryView = check;
        cell.accessibilityTraits |= UIAccessibilityTraitSelected;
    }
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index
{
    OblakoSetPreferredAudioMode(AudioModes[index.row]);
    [table deselectRowAtIndexPath:index animated:YES];
    [table reloadData];
}
@end

@interface SCCreditsController : UITableViewController
@end

@implementation SCCreditsController

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Авторы";
    OblakoStyleTable(self.tableView);
    self.tableView.allowsSelection = NO;
    self.tableView.tableFooterView = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table
{
    (void)table;
    return 3;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section
{
    (void)table;
    return section == 2 ? 3 : 1;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section
{
    (void)table;
    return section == 1 ? 12 : 32;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section
{
    CGFloat height = [self tableView:table heightForHeaderInSection:section];
    UIView *header = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, table.bounds.size.width, height)] autorelease];
    header.backgroundColor = OblakoBackgroundColor();
    if (section != 1) {
        UILabel *label = SettingsLabel(header.bounds.size.width - 20, height,
            section == 0 ? @"Разработчики" : @"Тестировщики");
        label.frame = CGRectOffset(label.frame, 10, 0);
        label.textAlignment = UITextAlignmentLeft;
        label.font = [UIFont boldSystemFontOfSize:14];
        [header addSubview:label];
    }
    return header;
}

- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)index
{
    (void)table;
    return index.section == 1 ? 86 : 51;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index
{
    (void)table;
    NSArray *testers = @[@"@rakamaqfo", @"@kirillshpitalev", @"@henkau"];
    UITableViewCell *cell;
    if (index.section == 0)
        cell = SettingsCell(@"@meg4creepdev", nil);
    else if (index.section == 1) {
        cell = SettingsCell(@"отдельная благодарность @sqmrakdev и @anazerka", @"За Yozora и наработки для плеера");
        cell.textLabel.numberOfLines = 2;
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    } else
        cell = SettingsCell([testers objectAtIndex:index.row], nil);
    cell.accessoryView = nil;
    return cell;
}
@end

typedef enum {
    SettingsTheme,
    SettingsAudio,
    SettingsComments,
    SettingsDiagnostics,
    SettingsSafari,
    SettingsCredits,
    SettingsRowCount
} SettingsRow;

@interface SCSettingsController : UITableViewController
@property (nonatomic, assign) id<OblakoLibraryDelegate> browserDelegate;
@end

@implementation SCSettingsController
@synthesize browserDelegate = _browserDelegate;

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Настройки";
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self updateAppearance];
}

- (void)updateAppearance
{
    OblakoStyleTable(self.tableView);
    NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"SoundwispRelease"];
    self.tableView.tableFooterView = SettingsLabel(self.tableView.bounds.size.width, 56,
        [NSString stringWithFormat:@"soundwisp %@ · armv7", version]);
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section
{
    (void)table;
    (void)section;
    return SettingsRowCount;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index
{
    (void)table;
    switch (index.row) {
    case SettingsAudio: return SettingsCell(@"Качество звука", OblakoAudioModeTitle(OblakoPreferredAudioMode()));
    case SettingsDiagnostics: return SettingsCell(@"Диагностика", @"Подключение и проверка звука");
    case SettingsSafari: return SettingsCell(@"SoundCloud в Safari", @"Сайт и вход в аккаунт");
    case SettingsCredits: return SettingsCell(@"Авторы", nil);
    default: break;
    }
    BOOL theme = index.row == SettingsTheme;
    UITableViewCell *cell = theme ? SettingsCell(@"Светлая тема", nil) : SettingsCell(@"Комментарии", @"Таймкоды в плеере");
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UISwitch *toggle = [[[UISwitch alloc] initWithFrame:CGRectZero] autorelease];
    toggle.on = theme ? OblakoLightTheme() : [[NSUserDefaults standardUserDefaults] boolForKey:OblakoCommentsKey];
    toggle.onTintColor = OblakoAccentColor();
    toggle.accessibilityLabel = cell.textLabel.text;
    [toggle addTarget:self action:theme ? @selector(themeChanged:) : @selector(commentsChanged:)
        forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index
{
    [table deselectRowAtIndexPath:index animated:YES];
    switch (index.row) {
    case SettingsAudio:
        [self.navigationController pushViewController:[[[SCAudioModeController alloc]
            initWithStyle:UITableViewStylePlain] autorelease] animated:YES];
        break;
    case SettingsDiagnostics:
        [self.navigationController pushViewController:OblakoTester(self.browserDelegate) animated:YES];
        break;
    case SettingsSafari:
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://soundcloud.com/"]];
        break;
    case SettingsCredits:
        [self.navigationController pushViewController:[[[SCCreditsController alloc]
            initWithStyle:UITableViewStylePlain] autorelease] animated:YES];
        break;
    default:
        break;
    }
}

- (void)themeChanged:(UISwitch *)toggle
{
    OblakoSetLightTheme(toggle.on);
    [self updateAppearance];
}

- (void)commentsChanged:(UISwitch *)toggle
{
    [[NSUserDefaults standardUserDefaults] setBool:toggle.on forKey:OblakoCommentsKey];
}
@end

UIViewController *OblakoSettings(id<OblakoLibraryDelegate> delegate)
{
    SCSettingsController *controller = [[[SCSettingsController alloc] initWithStyle:UITableViewStylePlain] autorelease];
    controller.browserDelegate = delegate;
    return controller;
}

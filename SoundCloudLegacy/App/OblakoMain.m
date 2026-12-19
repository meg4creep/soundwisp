// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>
#import "OblakoLibrary.h"
#import "OblakoLocalization.h"
#import "OblakoNetwork.h"
#import "OblakoPlayer.h"
#import "OblakoPlaylists.h"
#import "OblakoPreferences.h"
#include "yozora_core.h"

static UIStatusBarStyle StatusBarStyle(void)
{
    if (OblakoLightTheme())
        return UIStatusBarStyleDefault;
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 70000
    if (@available(iOS 7.0, *))
        return UIStatusBarStyleLightContent;
#endif
    return UIStatusBarStyleBlackOpaque;
}

static void ApplyWindowTheme(UIWindow *window)
{
    window.backgroundColor = OblakoBackgroundColor();
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 130000
    if (@available(iOS 13.0, *))
        window.overrideUserInterfaceStyle = OblakoLightTheme() ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
#endif
}

@interface OblakoAppDelegate : UIResponder <UIApplicationDelegate, OblakoLibraryDelegate, UITabBarControllerDelegate>
@property (nonatomic, retain) UIWindow *window;
@end

@implementation OblakoAppDelegate {
    OblakoPlayer *_player;
    UITabBarController *_tabs;
}
@synthesize window = _window;

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options
{
    (void)options;
    [[NSUserDefaults standardUserDefaults] registerDefaults:
        [NSDictionary dictionaryWithObject:[NSNumber numberWithBool:YES] forKey:@"soundwisp.networkLogging"]];
    OblakoNetworkLog(OblakoL(@"log-app-start"));
    [application setStatusBarStyle:StatusBarStyle()];
    _player = [[OblakoPlayer alloc] init];
    _tabs = [OblakoTabs(self, _player) retain];
    _tabs.delegate = self;
    _window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    ApplyWindowTheme(_window);
    _window.rootViewController = _tabs;
    [_window makeKeyAndVisible];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(appearanceChanged:)
        name:OblakoAppearanceChanged object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(languageChanged:)
        name:OblakoLanguageChanged object:nil];
    return YES;
}

- (void)languageChanged:(NSNotification *)note
{
    (void)note;
    OblakoLocalizeTabs(_tabs);
}

- (void)appearanceChanged:(NSNotification *)note
{
    (void)note;
    ApplyWindowTheme(_window);
    [[UIApplication sharedApplication] setStatusBarStyle:StatusBarStyle()];
    OblakoStyleTabs(_tabs);
}

- (void)tabBarController:(UITabBarController *)tabs didSelectViewController:(UIViewController *)controller
{
    (void)controller;
    OblakoNetworkLog([NSString stringWithFormat:OblakoL(@"log-tab-selected"), (unsigned long)tabs.selectedIndex + 1]);
}

- (void)applicationDidEnterBackground:(UIApplication *)application
{
    (void)application;
    [_player publishNowPlaying];
    OblakoNetworkLog(OblakoL(@"log-app-background"));
}

- (void)remoteControlReceivedWithEvent:(UIEvent *)event
{
    [_player handlePlaybackRemoteEvent:event];
}

- (void)applicationWillEnterForeground:(UIApplication *)application
{
    (void)application;
    OblakoNetworkLog(OblakoL(@"log-app-foreground"));
}

- (BOOL)openOblakoPlaylist:(NSArray *)tracks atIndex:(NSUInteger)index
{
    if (![_player playTracks:tracks atIndex:index])
        return NO;
    UINavigationController *playerNavigation = [_player navigationController];
    [playerNavigation popToRootViewControllerAnimated:NO];
    _tabs.selectedViewController = playerNavigation;
    return YES;
}

- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application
{
    (void)application;
    OblakoLogMemory(OblakoL(@"log-memory-warning"));
    yozora_release_memory_async();
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_window release];
    [_tabs release];
    [_player release];
    [super dealloc];
}
@end

int main(int argc, char **argv)
{
    @autoreleasepool {
        if (OblakoLowMemoryDevice() && [[NSProcessInfo processInfo] physicalMemory] >= 400ULL * 1024 * 1024)
            setenv("YOZORA_DEVICE_MEMORY_MB", "384", 0);
        // Keep the pinned engine initialization before UIKit claims executable memory.
#if defined(__arm64__)
    // Yozora defaults to its interpreter on arm64, where executable mappings
    // may be rejected on launch on newer iOS versions.
    yozora_set_jit_requested(0);
#else
        yozora_set_jit_requested(1);
#endif
        yozora_initialize_javascript();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([OblakoAppDelegate class]));
    }
}

// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>

@protocol OblakoLibraryDelegate <NSObject>
- (BOOL)openOblakoPlaylist:(NSArray *)tracks atIndex:(NSUInteger)index;
@end

UITabBarController *OblakoTabs(id<OblakoLibraryDelegate> delegate, UIViewController *player);
void OblakoLocalizeTabs(UITabBarController *tabs);
void OblakoStyleTabs(UITabBarController *tabs);
NSURL *OblakoPublicTrackURL(NSURL *url);
NSURL *OblakoPlayerURL(NSURL *url);
NSURL *OblakoWidgetTrackURL(NSURL *url);
NSString *OblakoArtistForTrack(NSDictionary *entry);
NSOperation *OblakoFetchTrackMetadata(NSURL *url,
    void (^completion)(NSString *title, NSString *artist, NSURL *thumbnail));

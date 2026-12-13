// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>

@interface OblakoPlayer : UIViewController
- (BOOL)playTracks:(NSArray *)tracks atIndex:(NSUInteger)index;
- (void)publishNowPlaying;
- (void)handlePlaybackRemoteEvent:(UIEvent *)event;
@end

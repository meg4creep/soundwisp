// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>
@protocol OblakoLibraryDelegate;

NSOperation *OblakoFetchEmbed(NSString *encodedURL, void (^completion)(NSData *data));
NSOperation *OblakoFetchArtworkData(NSURL *url, void (^completion)(NSData *data));
NSOperation *OblakoFetchSearchThumbnail(NSURL *url, void (^completion)(NSData *data));
CGImageRef OblakoCreateArtworkThumbnail(NSData *data, NSUInteger maxPixels);
void OblakoFetchCommentPage(NSURL *track, void (^completion)(NSData *data));
void OblakoNetworkLog(NSString *event);
BOOL OblakoLowMemoryDevice(void);
void OblakoLogMemory(NSString *stage);
UIViewController *OblakoNetworkSettings(void);
UIViewController *OblakoTester(id<OblakoLibraryDelegate> delegate);

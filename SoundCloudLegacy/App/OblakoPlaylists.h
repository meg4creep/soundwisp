// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoLibrary.h"
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 60000
#define OblakoTextLeft NSTextAlignmentLeft
#define OblakoTextCenter NSTextAlignmentCenter
#define OblakoTextRight NSTextAlignmentRight
#define OblakoTextWrap NSLineBreakByWordWrapping
#define OblakoTextTruncate NSLineBreakByTruncatingTail
#else
#define OblakoTextLeft UITextAlignmentLeft
#define OblakoTextCenter UITextAlignmentCenter
#define OblakoTextRight UITextAlignmentRight
#define OblakoTextWrap UILineBreakModeWordWrap
#define OblakoTextTruncate UILineBreakModeTailTruncation
#endif


UIColor *OblakoBackgroundColor(void);
UIColor *OblakoSurfaceColor(void);
UIColor *OblakoAccentColor(void);
UIColor *OblakoTextColor(void);
UIColor *OblakoSecondaryTextColor(void);
UIColor *OblakoPlaceholderColor(void);
UIImage *OblakoFlatColorImage(UIColor *color);
void OblakoStyleNavigation(UINavigationController *navigation);
void OblakoStyleTable(UITableView *table);
void OblakoStyleCell(UITableViewCell *cell);
UIViewController *OblakoPlaylists(id<OblakoLibraryDelegate> delegate);
void OblakoChoosePlaylist(UIViewController *source, NSURL *url, NSString *title, NSString *artist);
void OblakoShareTrack(UIViewController *source, NSURL *url);

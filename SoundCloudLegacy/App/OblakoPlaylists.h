// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoLibrary.h"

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

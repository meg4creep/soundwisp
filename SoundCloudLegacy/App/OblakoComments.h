// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>

extern NSString *const OblakoCommentsKey;
UIViewController *OblakoComments(NSURL *track, BOOL (^seek)(double seconds));

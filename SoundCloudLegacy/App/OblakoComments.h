// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>

extern NSString *const OblakoCommentsKey;
extern NSString *const OblakoCommentPageUpdated;

@interface OblakoCommentPage : NSObject
@property (nonatomic, readonly) NSURL *track;
@property (nonatomic, readonly) NSArray *rows;
@property (nonatomic, readonly, getter=isLoading) BOOL loading;
- (id)initWithTrack:(NSURL *)track;
- (void)load;
@end

UIViewController *OblakoComments(OblakoCommentPage *page, BOOL (^seek)(double seconds));

// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>
#include "yozora_core.h"

@class OblakoWebJob;

@protocol OblakoWebJobDelegate <NSObject>
@optional
- (void)webJob:(OblakoWebJob *)job mediaRequest:(const yozora_media_request *)request;
@required
- (void)webJobWillRetry:(OblakoWebJob *)job;
- (void)webJob:(OblakoWebJob *)job failed:(NSString *)message;
@end

// Call from the main thread. The owner cancels before releasing its job.
@interface OblakoWebJob : NSObject
@property (nonatomic, readonly) unsigned jobID;
- (id)initWithTrackURL:(NSURL *)track delegate:(id<OblakoWebJobDelegate>)delegate;
- (void)startAt:(CFTimeInterval)selectedAt;
- (void)cancel;
- (void)reportMedia:(unsigned)media event:(yozora_media_event_kind)event value:(double)value;
@end

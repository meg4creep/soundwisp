// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

NSString *OblakoDownloadLinkError(NSURL *url);
NSOperation *OblakoDownloadAudio(NSURL *url, NSString *folder,
    void (^progress)(NSOperation *, unsigned long long bytes, unsigned long long total),
    void (^completion)(NSOperation *, NSString *error));

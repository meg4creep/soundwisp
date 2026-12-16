// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>
#include "OblakoSearchMarkup.h"

NSOperation *OblakoSearchResults(NSString *encodedQuery, OblakoSearchCategory category,
    void (^completion)(NSOperation *operation, NSArray *entries, NSError *error));

NSOperation *OblakoSearchMore(NSString *encodedQuery, OblakoSearchCategory category,
    NSUInteger offset, NSArray *existing,
    void (^completion)(NSOperation *operation, NSArray *entries, NSUInteger nextOffset, BOOL hasMore, NSError *error));

NSOperation *OblakoCollectionTracks(NSURL *url, OblakoSearchCategory category,
    void (^completion)(NSOperation *operation, NSArray *entries, NSError *error));
NSOperation *OblakoCollectionMore(NSURL *url, OblakoSearchCategory category, NSUInteger offset, NSArray *existing,
    void (^completion)(NSOperation *operation, NSArray *entries, NSUInteger nextOffset, BOOL hasMore, NSError *error));

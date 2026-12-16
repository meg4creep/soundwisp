// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

extern NSString *const OblakoLanguageChanged;

typedef enum {
    OblakoLanguageSystem,
    OblakoLanguageRussian,
    OblakoLanguageEnglish,
    OblakoLanguageCount
} OblakoLanguage;

OblakoLanguage OblakoPreferredLanguage(void);
void OblakoSetPreferredLanguage(OblakoLanguage language);
NSString *OblakoLanguageTitle(OblakoLanguage language);
NSString *OblakoL(NSString *key);

// Keep the status code with the message key until the UI displays it.
NSError *OblakoError(NSString *key, long httpStatus);
NSString *OblakoErrorText(NSError *error);

// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoLocalization.h"
#import <dispatch/dispatch.h>

NSString *const OblakoLanguageChanged = @"soundwisp.languageChanged";
static NSString *const LanguageKey = @"soundwisp.language";

OblakoLanguage OblakoPreferredLanguage(void)
{
    NSInteger language = [[NSUserDefaults standardUserDefaults] integerForKey:LanguageKey];
    return language >= 0 && language < OblakoLanguageCount ? (OblakoLanguage)language : OblakoLanguageSystem;
}

void OblakoSetPreferredLanguage(OblakoLanguage language)
{
    if (language >= OblakoLanguageCount || language == OblakoPreferredLanguage())
        return;
    [[NSUserDefaults standardUserDefaults] setInteger:language forKey:LanguageKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:OblakoLanguageChanged object:nil];
}

NSString *OblakoLanguageTitle(OblakoLanguage language)
{
    switch (language) {
    case OblakoLanguageRussian: return OblakoL(@"language-russian");
    case OblakoLanguageEnglish: return OblakoL(@"language-english");
    default: return OblakoL(@"language-system");
    }
}

NSString *OblakoL(NSString *key)
{
    if (!key)
        return nil;
    static NSBundle *russian, *english;
    static BOOL systemEnglish;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSBundle *main = [NSBundle mainBundle];
        russian = [[NSBundle alloc] initWithPath:[main pathForResource:@"ru" ofType:@"lproj"]];
        english = [[NSBundle alloc] initWithPath:[main pathForResource:@"en" ofType:@"lproj"]];
        systemEnglish = YES;
        for (NSString *identifier in [NSLocale preferredLanguages]) {
            NSString *language = [[NSLocale componentsFromLocaleIdentifier:identifier] objectForKey:NSLocaleLanguageCode];
            if ([language isEqualToString:@"en"] || [language isEqualToString:@"ru"]) {
                systemEnglish = [language isEqualToString:@"en"];
                break;
            }
        }
    });
    OblakoLanguage language = OblakoPreferredLanguage();
    BOOL useEnglish = language == OblakoLanguageEnglish || (language == OblakoLanguageSystem && systemEnglish);
    NSString *fallback = [russian localizedStringForKey:key value:key table:nil] ?: key;
    return useEnglish ? [english localizedStringForKey:key value:fallback table:nil] ?: fallback : fallback;
}

NSError *OblakoError(NSString *key, long httpStatus)
{
    return [NSError errorWithDomain:@"soundwisp" code:httpStatus
        userInfo:[NSDictionary dictionaryWithObject:key forKey:@"messageKey"]];
}

NSString *OblakoErrorText(NSError *error)
{
    NSString *text = OblakoL([[error userInfo] objectForKey:@"messageKey"]);
    return error.code ? [NSString stringWithFormat:text, (long)error.code] : text;
}

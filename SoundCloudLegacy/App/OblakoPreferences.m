// SPDX-License-Identifier: GPL-3.0-only
#import "OblakoLocalization.h"
#import "OblakoPreferences.h"

NSString *const OblakoAppearanceChanged = @"soundwisp.appearanceChanged";
static NSString *const LightThemeKey = @"soundwisp.lightTheme";
static NSString *const AudioModeKey = @"soundwisp.audioMode";

BOOL OblakoLightTheme(void)
{
    return [[NSUserDefaults standardUserDefaults] boolForKey:LightThemeKey];
}

void OblakoSetLightTheme(BOOL light)
{
    if (light == OblakoLightTheme())
        return;
    [[NSUserDefaults standardUserDefaults] setBool:light forKey:LightThemeKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:OblakoAppearanceChanged object:nil];
}

OblakoAudioMode OblakoPreferredAudioMode(void)
{
    NSInteger mode = [[NSUserDefaults standardUserDefaults] integerForKey:AudioModeKey];
    return mode == OblakoAudioSpeed || mode == OblakoAudioQuality ? (OblakoAudioMode)mode : OblakoAudioBalanced;
}

void OblakoSetPreferredAudioMode(OblakoAudioMode mode)
{
    [[NSUserDefaults standardUserDefaults] setInteger:mode forKey:AudioModeKey];
}

NSString *OblakoAudioModeTitle(OblakoAudioMode mode)
{
    switch (mode) {
    case OblakoAudioSpeed: return OblakoL(@"audio-speed");
    case OblakoAudioQuality: return OblakoL(@"audio-quality");
    default: return OblakoL(@"audio-balanced");
    }
}

NSString *OblakoArchitecture(void)
{
#if defined(__arm64__)
    return @"arm64";
#else
    return @"armv7";
#endif
}

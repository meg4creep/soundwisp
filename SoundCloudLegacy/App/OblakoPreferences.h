// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>
#include "OblakoAudioQuality.h"

extern NSString *const OblakoAppearanceChanged;
BOOL OblakoLightTheme(void);
void OblakoSetLightTheme(BOOL light);
OblakoAudioMode OblakoPreferredAudioMode(void);
void OblakoSetPreferredAudioMode(OblakoAudioMode mode);
NSString *OblakoAudioModeTitle(OblakoAudioMode mode);
NSString *OblakoArchitecture(void);

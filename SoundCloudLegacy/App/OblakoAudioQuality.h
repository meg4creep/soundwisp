// SPDX-License-Identifier: GPL-3.0-only
#ifndef OBLAKO_AUDIO_QUALITY_H
#define OBLAKO_AUDIO_QUALITY_H
#include <stddef.h>

typedef enum {
    OblakoAudioBalanced,
    OblakoAudioSpeed,
    OblakoAudioQuality
} OblakoAudioMode;

// Returns an owned master playlist with the selected compatible variant, or NULL to keep the original.
char *oblako_select_hls_variant(const char *text, size_t length, int mode, size_t *selected_length);
#endif

// SPDX-License-Identifier: GPL-3.0-only
#ifndef OBLAKO_SEARCH_MARKUP_H
#define OBLAKO_SEARCH_MARKUP_H
#include <stddef.h>

typedef enum {
    OblakoSearchAll,
    OblakoSearchTracks,
    OblakoSearchProfiles,
    OblakoSearchPlaylists,
    OblakoSearchCategoryCount
} OblakoSearchCategory;

typedef void (*OblakoSearchLink)(void *context, const char *address, const char *title,
                                 const char *subtitle, const char *artwork);
// Returns the number of inspected cells, 0 for an empty result, or -1 for an unexpected page.
int OblakoReadSearchMarkup(const char *html, size_t length, OblakoSearchCategory category,
                           OblakoSearchLink link, void *context);
int OblakoReadCollectionMarkup(const char *html, size_t length, OblakoSearchLink link, void *context);
#endif

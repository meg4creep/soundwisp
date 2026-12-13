// SPDX-License-Identifier: GPL-3.0-only
#include "OblakoAudioQuality.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

struct Line { const char *start, *end, *next; };
struct Variant { struct Line tag; struct Line uri; uint32_t bandwidth; const char *codec; size_t codec_length; };

static struct Line read_line(const char *start, const char *limit)
{
    const char *newline = memchr(start, '\n', (size_t)(limit - start));
    const char *end = newline ? newline : limit;
    struct Line line = { start, end, newline ? newline + 1 : limit };
    if (line.end > start && line.end[-1] == '\r')
        --line.end;
    return line;
}

static int starts(struct Line line, const char *tag)
{
    size_t size = strlen(tag);
    return (size_t)(line.end - line.start) >= size && memcmp(line.start, tag, size) == 0;
}

static int is_attribute(const char *name, const char *end, const char *expected)
{
    size_t size = strlen(expected);
    return (size_t)(end - name) == size && memcmp(name, expected, size) == 0;
}

static int read_attributes(struct Variant *variant)
{
    const char *end = variant->tag.end;
    const char *cursor = variant->tag.start + sizeof("#EXT-X-STREAM-INF:") - 1;
    while (cursor < end) {
        const char *name = cursor;
        while (cursor < end && *cursor != '=' && *cursor != ',')
            ++cursor;
        if (cursor == end || *cursor != '=')
            return 0;
        const char *equals = cursor++;
        int quoted = cursor < end && *cursor == '"';
        if (quoted)
            ++cursor;
        const char *value = cursor;
        while (cursor < end && *cursor != (quoted ? '"' : ','))
            ++cursor;
        const char *value_end = cursor;
        if (quoted && (cursor == end || (++cursor < end && *cursor != ',')))
            return 0;

        if (is_attribute(name, equals, "BANDWIDTH")) {
            if (quoted || value == value_end || variant->bandwidth)
                return 0;
            while (value < value_end) {
                unsigned digit = (unsigned char)*value++ - '0';
                if (digit > 9 || variant->bandwidth > (UINT32_MAX - digit) / 10)
                    return 0;
                variant->bandwidth = variant->bandwidth * 10 + digit;
            }
        } else if (is_attribute(name, equals, "CODECS")) {
            if (!quoted || variant->codec ||
                (!is_attribute(value, value_end, "mp4a.40.2") &&
                 !is_attribute(value, value_end, "mp4a.40.5") &&
                 !is_attribute(value, value_end, "mp4a.40.29")))
                return 0;
            variant->codec = value;
            variant->codec_length = (size_t)(value_end - value);
        } else if (is_attribute(name, equals, "RESOLUTION") || is_attribute(name, equals, "VIDEO") ||
                   is_attribute(name, equals, "FRAME-RATE") || is_attribute(name, equals, "AUDIO")) {
            return 0;
        }
        if (cursor < end)
            ++cursor;
    }
    return variant->bandwidth > 0;
}

char *oblako_select_hls_variant(const char *text, size_t length, int mode, size_t *selected_length)
{
    if (!text || !length || !selected_length || (mode != OblakoAudioSpeed && mode != OblakoAudioQuality))
        return NULL;
    const char *limit = text + length;
    struct Line header = read_line(text, limit);
    if (!is_attribute(header.start, header.end, "#EXTM3U"))
        return NULL;
    struct Variant chosen = {0};
    size_t variants = 0;
    int different_bandwidths = 0;
    for (const char *cursor = header.next; cursor < limit;) {
        struct Line line = read_line(cursor, limit);
        cursor = line.next;
        if (line.start == line.end)
            continue;
        if (*line.start != '#' || starts(line, "#EXT-X-MEDIA:") || starts(line, "#EXT-X-I-FRAME-STREAM-INF:") ||
            starts(line, "#EXT-X-IMAGE-STREAM-INF:") || starts(line, "#EXTINF:"))
            return NULL;
        if (!starts(line, "#EXT-X-STREAM-INF:"))
            continue;
        struct Variant candidate = { .tag = line, .uri = read_line(cursor, limit) };
        cursor = candidate.uri.next;
        if (candidate.uri.start == candidate.uri.end || *candidate.uri.start == '#' || !read_attributes(&candidate))
            return NULL;
        if (variants && (chosen.codec_length != candidate.codec_length ||
            (chosen.codec_length && memcmp(chosen.codec, candidate.codec, chosen.codec_length))))
            return NULL;
        if (variants && chosen.bandwidth != candidate.bandwidth)
            different_bandwidths = 1;
        if (!variants || (mode == OblakoAudioSpeed ? candidate.bandwidth < chosen.bandwidth : candidate.bandwidth > chosen.bandwidth))
            chosen = candidate;
        ++variants;
    }
    if (!different_bandwidths)
        return NULL;

    char *result = malloc(length + 1);
    if (!result)
        return NULL;
    size_t used = 0;
    for (const char *cursor = text; cursor < limit;) {
        struct Line line = read_line(cursor, limit);
        cursor = line.next;
        if (starts(line, "#EXT-X-STREAM-INF:")) {
            cursor = read_line(cursor, limit).next;
            if (line.start != chosen.tag.start)
                continue;
        }
        size_t bytes = (size_t)(cursor - line.start);
        memcpy(result + used, line.start, bytes);
        used += bytes;
    }
    result[used] = '\0';
    *selected_length = used;
    return result;
}

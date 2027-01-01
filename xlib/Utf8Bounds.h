/* UTF-8 byte-boundary helpers shared by the prompt engine and native pins. */
#ifndef DD_UTF8_BOUNDS_H
#define DD_UTF8_BOUNDS_H

#include <stddef.h>
#include <string.h>

/* Return the validated byte length of the first UTF-8 scalar in s.
 * Input: s points to a NUL-terminated byte string with a non-NUL first byte.
 * Output: 1 for ASCII or any malformed byte; otherwise 2, 3, or 4.
 * Each continuation is checked only after confirming it is not the NUL,
 * keeping every read within the string's allocated terminator boundary.
 */
static size_t utf8_char_len(const unsigned char *s) {
    unsigned char a = s[0];
    if (a < 0x80) return 1;

    if (a >= 0xC2 && a <= 0xDF) {
        unsigned char b = s[1];
        return (b >= 0x80 && b <= 0xBF) ? 2 : 1;
    }

    if (a >= 0xE0 && a <= 0xEF) {
        unsigned char b = s[1];
        if (b == '\0' || b < 0x80 || b > 0xBF) return 1;
        if ((a == 0xE0 && b < 0xA0) || (a == 0xED && b > 0x9F)) return 1;
        unsigned char c = s[2];
        return (c >= 0x80 && c <= 0xBF) ? 3 : 1;
    }

    if (a >= 0xF0 && a <= 0xF4) {
        unsigned char b = s[1];
        if (b == '\0' || b < 0x80 || b > 0xBF) return 1;
        if ((a == 0xF0 && b < 0x90) || (a == 0xF4 && b > 0x8F)) return 1;
        unsigned char c = s[2];
        if (c == '\0' || c < 0x80 || c > 0xBF) return 1;
        unsigned char d = s[3];
        return (d >= 0x80 && d <= 0xBF) ? 4 : 1;
    }

    return 1;
}

/* Count each valid scalar or malformed byte as one display character.
 * Input: s points to a NUL-terminated UTF-8 byte string.
 * Output: the number of scalars and malformed bytes before the terminator.
 */
static size_t utf8_count(const char *s) {
    size_t n = 0;
    const unsigned char *p = (const unsigned char *)s;
    while (*p) { p += utf8_char_len(p); n++; }
    return n;
}

/* Return the first scalar's safe byte length, or zero for an empty string.
 * Input: s is a possibly NULL, NUL-terminated UTF-8 byte string.
 * Output: zero when empty, otherwise a validated length from one to four.
 */
static size_t utf8_first_char_len(const char *s) {
    if (!s || !*s) return 0;
    return utf8_char_len((const unsigned char *)s);
}

/* Copy the first scalar without reading or writing beyond supplied storage.
 * Input: s is a possibly NULL, NUL-terminated UTF-8 string; out has capacity bytes.
 * Output: copied byte count, or zero for empty input or insufficient capacity;
 *         a successful copy is NUL-terminated.
 */
static size_t utf8_first_char_copy(const char *s, char *out, size_t capacity) {
    size_t length = utf8_first_char_len(s);
    if (!length || !out || capacity <= length) return 0;
    memcpy(out, s, length);
    out[length] = '\0';
    return length;
}

#endif

#include <stdint.h>
#include <stddef.h>

/* This object is linked into SolEngine. The ABI matches the original cdecl
 * OKGR_AlphaSimpleBufPalAlpha_Draw_16 import; no okgf.dll replacement. */
#define OKGF_CALL __cdecl
#define OKGF_RECT_ARGS void *dest, int32_t dest_pitch, int32_t dest_x, int32_t dest_y, \
    const void *source, int32_t source_pitch, int32_t source_x, int32_t source_y, \
    int32_t width, int32_t height

typedef struct {
    uint16_t solid;
    uint16_t source_part;
    uint8_t alpha;
} PaletteEntry;

static uint8_t r_term[64][32], g_term[64][64], b_term[64][32];
static int ready;

static unsigned scale63(unsigned channel, unsigned factor) {
    unsigned product = channel * factor;
    return (product - (unsigned)(factor > 32 && channel != 0)) / 63;
}

void alpha_fast_init(void) {
    for (unsigned a = 0; a < 64; ++a) {
        for (unsigned c = 0; c < 32; ++c) {
            r_term[a][c] = (uint8_t)scale63(c, a);
            b_term[a][c] = r_term[a][c];
        }
        for (unsigned c = 0; c < 64; ++c)
            g_term[a][c] = (uint8_t)scale63(c, a);
    }
    ready = 1;
}

void OKGF_CALL alpha_fast_16(OKGF_RECT_ARGS, const void *palette) {
    PaletteEntry entries[256];
    const uint8_t *pal = (const uint8_t *)palette;
    const uint8_t *src = (const uint8_t *)source + (ptrdiff_t)source_y * source_pitch + source_x;
    uint8_t *dst = (uint8_t *)dest + (ptrdiff_t)dest_y * dest_pitch + 2 * (ptrdiff_t)dest_x;
    if (!ready) alpha_fast_init();
    for (unsigned i = 0; i < 256; ++i) {
        const uint8_t *p = pal + 4 * i;
        unsigned a = p[3] >> 2;
        unsigned r = p[0] >> 3, g = p[1] >> 2, b = p[2] >> 3;
        entries[i].alpha = (uint8_t)a;
        entries[i].solid = (uint16_t)((r << 11) | (g << 5) | b);
        entries[i].source_part = (uint16_t)((r_term[a][r] << 11) |
                                             (g_term[a][g] << 5) | b_term[a][b]);
    }
    for (int32_t y = 0; y < height; ++y) {
        for (int32_t x = 0; x < width; ++x) {
            const PaletteEntry *entry = &entries[src[x]];
            unsigned a = entry->alpha;
            if (!a) continue;
            uint8_t *d = dst + 2 * (ptrdiff_t)x;
            if (a >= 62) {
                d[0] = (uint8_t)entry->solid;
                d[1] = (uint8_t)(entry->solid >> 8);
                continue;
            }
            unsigned old = (unsigned)d[0] | ((unsigned)d[1] << 8);
            unsigned remain = 63 - a;
            unsigned result = entry->source_part +
                              (r_term[remain][old >> 11] << 11) +
                              (g_term[remain][(old >> 5) & 63] << 5) +
                              b_term[remain][old & 31];
            d[0] = (uint8_t)result;
            d[1] = (uint8_t)(result >> 8);
        }
        src += source_pitch;
        dst += dest_pitch;
    }
}

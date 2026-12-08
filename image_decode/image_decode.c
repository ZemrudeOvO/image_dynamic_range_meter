// Small stb_image wrapper used as a fallback for image formats the linked
// raylib build does not decode (the Homebrew raylib bottle only enables PNG).
//
// STB_IMAGE_STATIC makes every stb symbol local to this translation unit, so
// this decoder can coexist with the stb_image copy embedded in libraylib
// without duplicate-symbol linker errors.

#define STB_IMAGE_IMPLEMENTATION
#define STB_IMAGE_STATIC

#include <stddef.h>

#include "stb_image.h"

unsigned char *image_decode_load_rgba(const char *filename, int *width, int *height) {
    // Force 4 channels so the result can be uploaded as R8G8B8A8.
    return stbi_load(filename, width, height, NULL, 4);
}

void image_decode_free_pixels(void *pixels) {
    stbi_image_free(pixels);
}

const char *image_decode_failure_reason(void) {
    return stbi_failure_reason();
}

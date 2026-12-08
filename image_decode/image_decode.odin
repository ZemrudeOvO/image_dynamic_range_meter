// Odin bindings for the small stb_image wrapper in image_decode.c.
//
// The wrapper exists because the raylib build linked by vendor:raylib may not
// include every image decoder (notably JPEG in the Homebrew bottle), while
// Odin's stb_image copy cannot be linked directly: its global stbi_* symbols
// collide with the copy embedded in libraylib.
package image_decode

import "core:c"

foreign import lib "libimage_decode.a"

@(default_calling_convention = "c", link_prefix = "image_decode_")
foreign lib {
	load_rgba      :: proc(filename: cstring, width, height: ^c.int) -> [^]u8 ---
	free_pixels    :: proc(pixels: rawptr) ---
	failure_reason :: proc() -> cstring ---
}

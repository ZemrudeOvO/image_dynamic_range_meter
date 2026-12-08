// Small hand-written conveniences on top of the generated cimgui bindings.
//
// The generated file intentionally mirrors the C API one-to-one.  These
// helpers only cover the most common ergonomic gaps when calling it from Odin.
package cimgui

import "core:fmt"
import "core:strings"

// vec2 builds an ImVec2 without calling the allocating C constructor.
vec2 :: proc(x, y: f32) -> ImVec2 {
	return {x, y}
}

// vec4 builds an ImVec4 without calling the allocating C constructor.
vec4 :: proc(x, y, z, w: f32) -> ImVec4 {
	return {x, y, z, w}
}

// color_u32 packs an RGBA color the same way as IM_COL32().
color_u32 :: proc(r, g, b, a: u8) -> u32 {
	return u32(r) | u32(g) << 8 | u32(b) << 16 | u32(a) << 24
}

// get_io is a short alias for igGetIO_Nil().
get_io :: proc() -> ^ImGuiIO {
	return igGetIO_Nil()
}

// texture_ref wraps a renderer texture handle (for example raylib's
// Texture2D.id) in an ImTextureRef that igImage()/ImDrawList_AddImage() accept.
//
// ImGui 1.93 stores either an ImTextureData pointer (for textures it manages)
// or a raw backend texture id.  For an application-owned texture we only need
// the raw id, so _TexData stays nil.
texture_ref :: proc(tex_id: ImTextureID) -> ImTextureRef {
	return {
		_TexID = tex_id,
	}
}

// text is a UTF-8 string convenience wrapper around igTextUnformatted.
//
// It temporarily allocates a null-terminated copy using context.temp_allocator;
// call free_all(context.temp_allocator) once per frame when using it.
text :: proc(value: string) {
	c := strings.clone_to_cstring(value, context.temp_allocator)
	igTextUnformatted(c, nil)
}

// textf formats an Odin format string ({} placeholders) and draws it.
//
// It allocates using context.temp_allocator; call
// free_all(context.temp_allocator) once per frame when using it.
textf :: proc(format: string, args: ..any) {
	c := fmt.ctprintf(format, ..args)
	igTextUnformatted(c, nil)
}

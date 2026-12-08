// A small Dear ImGui backend for raylib (Odin's vendor:raylib), implemented in
// pure Odin.
//
// Platform side: raylib window / mouse / keyboard / clipboard.
// Renderer side: rlgl immediate-mode triangles (raylib's own GL abstraction),
// so no extra C backend library is required.
//
// Usage:
//
//     raylib.InitWindow(...)
//     imgui_raylib.init()
//     defer imgui_raylib.shutdown()
//
//     for !raylib.WindowShouldClose() {
//         raylib.BeginDrawing()
//         imgui_raylib.new_frame()
//         // ... imgui UI ...
//         imgui_raylib.render()
//         raylib.EndDrawing()
//     }
package imgui_raylib

import "core:c"
import "core:fmt"
import "vendor:raylib"
import rl "vendor:raylib/rlgl"

import cimgui "../bindings/cimgui"

KEY_STATE_COUNT :: int(cimgui.ImGuiKey_NamedKey_COUNT)
MOUSE_BUTTON_COUNT :: int(cimgui.ImGuiMouseButton_COUNT)

Key_Pair :: struct {
	imgui:  cimgui.ImGuiKey,
	raylib: raylib.KeyboardKey,
}

// Physical keys that have a direct raylib counterpart.  Modifier chords
// (ImGuiMod_*) are synthesized separately from the left/right modifier keys.
key_pairs := [?]Key_Pair{
	// Letters
	{cimgui.ImGuiKey_A, raylib.KeyboardKey.A},
	{cimgui.ImGuiKey_B, raylib.KeyboardKey.B},
	{cimgui.ImGuiKey_C, raylib.KeyboardKey.C},
	{cimgui.ImGuiKey_D, raylib.KeyboardKey.D},
	{cimgui.ImGuiKey_E, raylib.KeyboardKey.E},
	{cimgui.ImGuiKey_F, raylib.KeyboardKey.F},
	{cimgui.ImGuiKey_G, raylib.KeyboardKey.G},
	{cimgui.ImGuiKey_H, raylib.KeyboardKey.H},
	{cimgui.ImGuiKey_I, raylib.KeyboardKey.I},
	{cimgui.ImGuiKey_J, raylib.KeyboardKey.J},
	{cimgui.ImGuiKey_K, raylib.KeyboardKey.K},
	{cimgui.ImGuiKey_L, raylib.KeyboardKey.L},
	{cimgui.ImGuiKey_M, raylib.KeyboardKey.M},
	{cimgui.ImGuiKey_N, raylib.KeyboardKey.N},
	{cimgui.ImGuiKey_O, raylib.KeyboardKey.O},
	{cimgui.ImGuiKey_P, raylib.KeyboardKey.P},
	{cimgui.ImGuiKey_Q, raylib.KeyboardKey.Q},
	{cimgui.ImGuiKey_R, raylib.KeyboardKey.R},
	{cimgui.ImGuiKey_S, raylib.KeyboardKey.S},
	{cimgui.ImGuiKey_T, raylib.KeyboardKey.T},
	{cimgui.ImGuiKey_U, raylib.KeyboardKey.U},
	{cimgui.ImGuiKey_V, raylib.KeyboardKey.V},
	{cimgui.ImGuiKey_W, raylib.KeyboardKey.W},
	{cimgui.ImGuiKey_X, raylib.KeyboardKey.X},
	{cimgui.ImGuiKey_Y, raylib.KeyboardKey.Y},
	{cimgui.ImGuiKey_Z, raylib.KeyboardKey.Z},
	// Digits
	{cimgui.ImGuiKey_0, raylib.KeyboardKey.ZERO},
	{cimgui.ImGuiKey_1, raylib.KeyboardKey.ONE},
	{cimgui.ImGuiKey_2, raylib.KeyboardKey.TWO},
	{cimgui.ImGuiKey_3, raylib.KeyboardKey.THREE},
	{cimgui.ImGuiKey_4, raylib.KeyboardKey.FOUR},
	{cimgui.ImGuiKey_5, raylib.KeyboardKey.FIVE},
	{cimgui.ImGuiKey_6, raylib.KeyboardKey.SIX},
	{cimgui.ImGuiKey_7, raylib.KeyboardKey.SEVEN},
	{cimgui.ImGuiKey_8, raylib.KeyboardKey.EIGHT},
	{cimgui.ImGuiKey_9, raylib.KeyboardKey.NINE},
	// Punctuation
	{cimgui.ImGuiKey_Apostrophe, raylib.KeyboardKey.APOSTROPHE},
	{cimgui.ImGuiKey_Comma, raylib.KeyboardKey.COMMA},
	{cimgui.ImGuiKey_Minus, raylib.KeyboardKey.MINUS},
	{cimgui.ImGuiKey_Period, raylib.KeyboardKey.PERIOD},
	{cimgui.ImGuiKey_Slash, raylib.KeyboardKey.SLASH},
	{cimgui.ImGuiKey_Semicolon, raylib.KeyboardKey.SEMICOLON},
	{cimgui.ImGuiKey_Equal, raylib.KeyboardKey.EQUAL},
	{cimgui.ImGuiKey_LeftBracket, raylib.KeyboardKey.LEFT_BRACKET},
	{cimgui.ImGuiKey_Backslash, raylib.KeyboardKey.BACKSLASH},
	{cimgui.ImGuiKey_RightBracket, raylib.KeyboardKey.RIGHT_BRACKET},
	{cimgui.ImGuiKey_GraveAccent, raylib.KeyboardKey.GRAVE},
	// Function keys
	{cimgui.ImGuiKey_F1, raylib.KeyboardKey.F1},
	{cimgui.ImGuiKey_F2, raylib.KeyboardKey.F2},
	{cimgui.ImGuiKey_F3, raylib.KeyboardKey.F3},
	{cimgui.ImGuiKey_F4, raylib.KeyboardKey.F4},
	{cimgui.ImGuiKey_F5, raylib.KeyboardKey.F5},
	{cimgui.ImGuiKey_F6, raylib.KeyboardKey.F6},
	{cimgui.ImGuiKey_F7, raylib.KeyboardKey.F7},
	{cimgui.ImGuiKey_F8, raylib.KeyboardKey.F8},
	{cimgui.ImGuiKey_F9, raylib.KeyboardKey.F9},
	{cimgui.ImGuiKey_F10, raylib.KeyboardKey.F10},
	{cimgui.ImGuiKey_F11, raylib.KeyboardKey.F11},
	{cimgui.ImGuiKey_F12, raylib.KeyboardKey.F12},
	// Editing / navigation
	{cimgui.ImGuiKey_Tab, raylib.KeyboardKey.TAB},
	{cimgui.ImGuiKey_LeftArrow, raylib.KeyboardKey.LEFT},
	{cimgui.ImGuiKey_RightArrow, raylib.KeyboardKey.RIGHT},
	{cimgui.ImGuiKey_UpArrow, raylib.KeyboardKey.UP},
	{cimgui.ImGuiKey_DownArrow, raylib.KeyboardKey.DOWN},
	{cimgui.ImGuiKey_PageUp, raylib.KeyboardKey.PAGE_UP},
	{cimgui.ImGuiKey_PageDown, raylib.KeyboardKey.PAGE_DOWN},
	{cimgui.ImGuiKey_Home, raylib.KeyboardKey.HOME},
	{cimgui.ImGuiKey_End, raylib.KeyboardKey.END},
	{cimgui.ImGuiKey_Insert, raylib.KeyboardKey.INSERT},
	{cimgui.ImGuiKey_Delete, raylib.KeyboardKey.DELETE},
	{cimgui.ImGuiKey_Backspace, raylib.KeyboardKey.BACKSPACE},
	{cimgui.ImGuiKey_Space, raylib.KeyboardKey.SPACE},
	{cimgui.ImGuiKey_Enter, raylib.KeyboardKey.ENTER},
	{cimgui.ImGuiKey_Escape, raylib.KeyboardKey.ESCAPE},
	{cimgui.ImGuiKey_Menu, raylib.KeyboardKey.KB_MENU},
	// Modifier keys (physical; ImGui derives io.KeyCtrl & friends from these
	// through the ImGuiMod_* events below).
	{cimgui.ImGuiKey_LeftCtrl, raylib.KeyboardKey.LEFT_CONTROL},
	{cimgui.ImGuiKey_LeftShift, raylib.KeyboardKey.LEFT_SHIFT},
	{cimgui.ImGuiKey_LeftAlt, raylib.KeyboardKey.LEFT_ALT},
	{cimgui.ImGuiKey_LeftSuper, raylib.KeyboardKey.LEFT_SUPER},
	{cimgui.ImGuiKey_RightCtrl, raylib.KeyboardKey.RIGHT_CONTROL},
	{cimgui.ImGuiKey_RightShift, raylib.KeyboardKey.RIGHT_SHIFT},
	{cimgui.ImGuiKey_RightAlt, raylib.KeyboardKey.RIGHT_ALT},
	{cimgui.ImGuiKey_RightSuper, raylib.KeyboardKey.RIGHT_SUPER},
	// Locks / system keys
	{cimgui.ImGuiKey_CapsLock, raylib.KeyboardKey.CAPS_LOCK},
	{cimgui.ImGuiKey_ScrollLock, raylib.KeyboardKey.SCROLL_LOCK},
	{cimgui.ImGuiKey_NumLock, raylib.KeyboardKey.NUM_LOCK},
	{cimgui.ImGuiKey_PrintScreen, raylib.KeyboardKey.PRINT_SCREEN},
	{cimgui.ImGuiKey_Pause, raylib.KeyboardKey.PAUSE},
	// Keypad
	{cimgui.ImGuiKey_Keypad0, raylib.KeyboardKey.KP_0},
	{cimgui.ImGuiKey_Keypad1, raylib.KeyboardKey.KP_1},
	{cimgui.ImGuiKey_Keypad2, raylib.KeyboardKey.KP_2},
	{cimgui.ImGuiKey_Keypad3, raylib.KeyboardKey.KP_3},
	{cimgui.ImGuiKey_Keypad4, raylib.KeyboardKey.KP_4},
	{cimgui.ImGuiKey_Keypad5, raylib.KeyboardKey.KP_5},
	{cimgui.ImGuiKey_Keypad6, raylib.KeyboardKey.KP_6},
	{cimgui.ImGuiKey_Keypad7, raylib.KeyboardKey.KP_7},
	{cimgui.ImGuiKey_Keypad8, raylib.KeyboardKey.KP_8},
	{cimgui.ImGuiKey_Keypad9, raylib.KeyboardKey.KP_9},
	{cimgui.ImGuiKey_KeypadDecimal, raylib.KeyboardKey.KP_DECIMAL},
	{cimgui.ImGuiKey_KeypadDivide, raylib.KeyboardKey.KP_DIVIDE},
	{cimgui.ImGuiKey_KeypadMultiply, raylib.KeyboardKey.KP_MULTIPLY},
	{cimgui.ImGuiKey_KeypadSubtract, raylib.KeyboardKey.KP_SUBTRACT},
	{cimgui.ImGuiKey_KeypadAdd, raylib.KeyboardKey.KP_ADD},
	{cimgui.ImGuiKey_KeypadEnter, raylib.KeyboardKey.KP_ENTER},
	{cimgui.ImGuiKey_KeypadEqual, raylib.KeyboardKey.KP_EQUAL},
}

State :: struct {
	initialized: bool,
	ctx:         ^cimgui.ImGuiContext,

	prev_focus:  bool,
	prev_mouse:  [MOUSE_BUTTON_COUNT]bool,
	prev_keys:   [KEY_STATE_COUNT]bool,
	prev_mods:   [4]bool, // ctrl, shift, alt, super

	cursor_hidden: bool,
	cursor:        cimgui.ImGuiMouseCursor,
}

g: State

// Marker stored in ImTextureData::BackendUserData for textures created by this
// backend, so shutdown() never unloads textures owned by user code.
backend_texture_marker: u8

@(private = "file")
is_backend_texture :: proc(tex: ^cimgui.ImTextureData) -> bool {
	return tex.BackendUserData == rawptr(&backend_texture_marker)
}

@(private = "file")
get_clipboard_text :: proc "c" (ctx: ^cimgui.ImGuiContext) -> cstring {
	return raylib.GetClipboardText()
}

@(private = "file")
set_clipboard_text :: proc "c" (ctx: ^cimgui.ImGuiContext, text: cstring) {
	raylib.SetClipboardText(text)
}

@(private = "file")
texture_from_data :: proc(tex: ^cimgui.ImTextureData) -> raylib.Texture2D {
	return raylib.Texture2D {
		id = c.uint(tex.TexID),
		width = c.int(tex.Width),
		height = c.int(tex.Height),
		mipmaps = 1,
		format = .UNCOMPRESSED_R8G8B8A8,
	}
}

@(private = "file")
update_texture :: proc(tex: ^cimgui.ImTextureData) {
	switch tex.Status {
	case cimgui.ImTextureStatus_WantCreate:
		image := raylib.Image {
			data    = rawptr(tex.Pixels),
			width   = c.int(tex.Width),
			height  = c.int(tex.Height),
			mipmaps = 1,
			format  = .UNCOMPRESSED_R8G8B8A8,
		}
		texture := raylib.LoadTextureFromImage(image)
		if texture.id != 0 {
			raylib.SetTextureFilter(texture, .BILINEAR)
			raylib.SetTextureWrap(texture, .CLAMP)
			tex.TexID = cimgui.ImTextureID(texture.id)
			tex.BackendUserData = rawptr(&backend_texture_marker)
			tex.Status = cimgui.ImTextureStatus_OK
		}

	case cimgui.ImTextureStatus_WantUpdates:
		// raylib's UpdateTexture() cannot express a source pitch, so upload the
		// whole (contiguous) atlas instead of individual sub-rectangles.  This
		// path is only taken when glyphs are added to the atlas.
		texture := texture_from_data(tex)
		raylib.UpdateTexture(texture, rawptr(tex.Pixels))
		tex.Status = cimgui.ImTextureStatus_OK

	case cimgui.ImTextureStatus_WantDestroy:
		if tex.UnusedFrames > 0 {
			texture := texture_from_data(tex)
			if texture.id != 0 {
				raylib.UnloadTexture(texture)
			}
			tex.TexID = 0
			tex.BackendUserData = nil
			tex.Status = cimgui.ImTextureStatus_Destroyed
		}

	case:
		// OK / Destroyed: nothing to do.
	}
}

@(private = "file")
update_mouse :: proc(io: ^cimgui.ImGuiIO) {
	if io.WantSetMousePos && (io.BackendFlags & cimgui.ImGuiBackendFlags_HasSetMousePos) != 0 {
		raylib.SetMousePosition(c.int(io.MousePos.x), c.int(io.MousePos.y))
	}

	pos := raylib.GetMousePosition()
	cimgui.ImGuiIO_AddMousePosEvent(io, pos[0], pos[1])

	for button in 0 ..< MOUSE_BUTTON_COUNT {
		down := raylib.IsMouseButtonDown(raylib.MouseButton(button))
		if down != g.prev_mouse[button] {
			cimgui.ImGuiIO_AddMouseButtonEvent(io, i32(button), down)
			g.prev_mouse[button] = down
		}
	}

	wheel := raylib.GetMouseWheelMoveV()
	if wheel[0] != 0 || wheel[1] != 0 {
		cimgui.ImGuiIO_AddMouseWheelEvent(io, wheel[0], wheel[1])
	}
}

@(private = "file")
update_keyboard :: proc(io: ^cimgui.ImGuiIO) {
	for pair in key_pairs {
		index := int(pair.imgui) - int(cimgui.ImGuiKey_NamedKey_BEGIN)
		down := raylib.IsKeyDown(pair.raylib)
		if down != g.prev_keys[index] {
			cimgui.ImGuiIO_AddKeyEvent(io, pair.imgui, down)
			g.prev_keys[index] = down
		}
	}

	// Dear ImGui 1.87+ backends must submit ImGuiMod_* key events explicitly.
	// ImGui then derives io.KeyCtrl / KeyShift / KeyAlt / KeySuper from them.
	mods := [4]bool{
		raylib.IsKeyDown(.LEFT_CONTROL) || raylib.IsKeyDown(.RIGHT_CONTROL),
		raylib.IsKeyDown(.LEFT_SHIFT) || raylib.IsKeyDown(.RIGHT_SHIFT),
		raylib.IsKeyDown(.LEFT_ALT) || raylib.IsKeyDown(.RIGHT_ALT),
		raylib.IsKeyDown(.LEFT_SUPER) || raylib.IsKeyDown(.RIGHT_SUPER),
	}
	mod_keys := [4]cimgui.ImGuiKey{
		cimgui.ImGuiMod_Ctrl,
		cimgui.ImGuiMod_Shift,
		cimgui.ImGuiMod_Alt,
		cimgui.ImGuiMod_Super,
	}
	for index in 0 ..< 4 {
		if mods[index] != g.prev_mods[index] {
			cimgui.ImGuiIO_AddKeyEvent(io, mod_keys[index], mods[index])
			g.prev_mods[index] = mods[index]
		}
	}

	for {
		char := raylib.GetCharPressed()
		if char == 0 {
			break
		}
		cimgui.ImGuiIO_AddInputCharacter(io, u32(char))
	}
}

@(private = "file")
map_cursor :: proc(cursor: cimgui.ImGuiMouseCursor) -> (raylib.MouseCursor, bool) {
	switch cursor {
	case cimgui.ImGuiMouseCursor_None:
		return .DEFAULT, false
	case cimgui.ImGuiMouseCursor_Arrow:
		return .ARROW, true
	case cimgui.ImGuiMouseCursor_TextInput:
		return .IBEAM, true
	case cimgui.ImGuiMouseCursor_ResizeAll:
		return .RESIZE_ALL, true
	case cimgui.ImGuiMouseCursor_ResizeNS:
		return .RESIZE_NS, true
	case cimgui.ImGuiMouseCursor_ResizeEW:
		return .RESIZE_EW, true
	case cimgui.ImGuiMouseCursor_ResizeNESW:
		return .RESIZE_NESW, true
	case cimgui.ImGuiMouseCursor_ResizeNWSE:
		return .RESIZE_NWSE, true
	case cimgui.ImGuiMouseCursor_Hand:
		return .POINTING_HAND, true
	case cimgui.ImGuiMouseCursor_NotAllowed:
		return .NOT_ALLOWED, true
	case:
		return .DEFAULT, true
	}
}

@(private = "file")
update_cursor :: proc() {
	io := cimgui.igGetIO_Nil()
	if io.MouseDrawCursor {
		if !g.cursor_hidden {
			raylib.HideCursor()
			g.cursor_hidden = true
		}
		return
	}

	cursor := cimgui.igGetMouseCursor()
	if cursor == cimgui.ImGuiMouseCursor_None {
		if !g.cursor_hidden {
			raylib.HideCursor()
			g.cursor_hidden = true
		}
		return
	}

	if g.cursor_hidden {
		raylib.ShowCursor()
		g.cursor_hidden = false
	}
	if cursor != g.cursor {
		mapped, ok := map_cursor(cursor)
		if ok {
			raylib.SetMouseCursor(mapped)
		}
		g.cursor = cursor
	}
}

@(private = "file")
release_all_input :: proc(io: ^cimgui.ImGuiIO) {
	for pair in key_pairs {
		index := int(pair.imgui) - int(cimgui.ImGuiKey_NamedKey_BEGIN)
		if g.prev_keys[index] {
			cimgui.ImGuiIO_AddKeyEvent(io, pair.imgui, false)
			g.prev_keys[index] = false
		}
	}
	mod_keys := [4]cimgui.ImGuiKey{
		cimgui.ImGuiMod_Ctrl,
		cimgui.ImGuiMod_Shift,
		cimgui.ImGuiMod_Alt,
		cimgui.ImGuiMod_Super,
	}
	for index in 0 ..< 4 {
		if g.prev_mods[index] {
			cimgui.ImGuiIO_AddKeyEvent(io, mod_keys[index], false)
			g.prev_mods[index] = false
		}
	}
	for button in 0 ..< MOUSE_BUTTON_COUNT {
		if g.prev_mouse[button] {
			cimgui.ImGuiIO_AddMouseButtonEvent(io, i32(button), false)
			g.prev_mouse[button] = false
		}
	}
}

// init creates the ImGui context and wires it to the current raylib window.
// The raylib window must already exist.
init :: proc() -> bool {
	if g.initialized {
		return true
	}
	if !raylib.IsWindowReady() {
		fmt.eprintln("imgui_raylib: InitWindow() must be called before init()")
		return false
	}

	ctx := cimgui.igCreateContext(nil)
	if ctx == nil {
		return false
	}
	g.ctx = ctx
	cimgui.igStyleColorsDark(nil)

	io := cimgui.igGetIO_Nil()
	io.BackendPlatformName = cstring("imgui_impl_raylib")
	io.BackendRendererName = cstring("imgui_impl_raylib")
	io.BackendFlags |= cimgui.ImGuiBackendFlags_RendererHasTextures
	io.BackendFlags |= cimgui.ImGuiBackendFlags_RendererHasVtxOffset
	io.BackendFlags |= cimgui.ImGuiBackendFlags_HasMouseCursors
	io.BackendFlags |= cimgui.ImGuiBackendFlags_HasSetMousePos
	io.ConfigFlags |= cimgui.ImGuiConfigFlags_NavEnableKeyboard

	platform_io := cimgui.igGetPlatformIO_Nil()
	platform_io.Platform_GetClipboardTextFn = get_clipboard_text
	platform_io.Platform_SetClipboardTextFn = set_clipboard_text
	platform_io.Renderer_TextureMaxWidth = 8192
	platform_io.Renderer_TextureMaxHeight = 8192

	g.prev_focus = raylib.IsWindowFocused()
	g.prev_mouse = {}
	g.prev_keys = {}
	g.prev_mods = {}
	g.cursor_hidden = false
	g.cursor = cimgui.ImGuiMouseCursor_Arrow
	g.initialized = true

	// Keep ImGui's focus state in sync with the window from the very first frame.
	cimgui.ImGuiIO_AddFocusEvent(io, g.prev_focus)
	return true
}

// shutdown unloads every texture created by this backend and destroys the
// ImGui context.
shutdown :: proc() {
	if !g.initialized {
		return
	}

	platform_io := cimgui.igGetPlatformIO_Nil()
	if platform_io != nil {
		for index in 0 ..< platform_io.Textures.Size {
			tex := platform_io.Textures.Data[index]
			if is_backend_texture(tex) {
				texture := texture_from_data(tex)
				if texture.id != 0 {
					raylib.UnloadTexture(texture)
				}
				tex.TexID = 0
				tex.BackendUserData = nil
			}
		}
	}

	if g.cursor_hidden {
		raylib.ShowCursor()
	}
	if g.ctx != nil {
		cimgui.igDestroyContext(g.ctx)
	}
	g = {}
}

// new_frame updates ImGui's IO from raylib and starts a new ImGui frame.
new_frame :: proc() {
	assert(g.initialized, "imgui_raylib.init() was not called")

	io := cimgui.igGetIO_Nil()
	io.DisplaySize = cimgui.ImVec2 {
		x = f32(raylib.GetScreenWidth()),
		y = f32(raylib.GetScreenHeight()),
	}
	io.DisplayFramebufferScale = cimgui.ImVec2{1, 1}

	delta := raylib.GetFrameTime()
	io.DeltaTime = delta > 0 ? delta : f32(1.0 / 60.0)

	focused := raylib.IsWindowFocused()
	if focused != g.prev_focus {
		cimgui.ImGuiIO_AddFocusEvent(io, focused)
		if !focused {
			release_all_input(io)
		}
		g.prev_focus = focused
	}

	update_mouse(io)
	update_keyboard(io)

	cimgui.igNewFrame()
	update_cursor()
}

// render finishes the ImGui frame and draws it through rlgl.  Call this after
// building the UI and before raylib.EndDrawing().
render :: proc() {
	assert(g.initialized, "imgui_raylib.init() was not called")

	cimgui.igRender()
	draw_data := cimgui.igGetDrawData()
	if draw_data == nil || !draw_data.Valid {
		return
	}
	render_draw_data(draw_data)
}

@(private = "file")
render_draw_data :: proc(draw_data: ^cimgui.ImDrawData) {
	fb_width := i32(draw_data.DisplaySize.x * draw_data.FramebufferScale.x + 0.5)
	fb_height := i32(draw_data.DisplaySize.y * draw_data.FramebufferScale.y + 0.5)
	if fb_width <= 0 || fb_height <= 0 {
		return
	}

	if draw_data.Textures != nil {
		for index in 0 ..< draw_data.Textures.Size {
			tex := draw_data.Textures.Data[index]
			if tex.Status != cimgui.ImTextureStatus_OK {
				update_texture(tex)
			}
		}
	}

	// Flush everything raylib has queued so ImGui is drawn on top of it.
	rl.DrawRenderBatchActive()
	rl.DisableDepthTest()
	rl.DisableBackfaceCulling()
	rl.EnableColorBlend()
	rl.SetBlendFactorsSeparate(
		rl.SRC_ALPHA, rl.ONE_MINUS_SRC_ALPHA,
		rl.ONE, rl.ONE_MINUS_SRC_ALPHA,
		rl.FUNC_ADD, rl.FUNC_ADD,
	)

	for list_index in 0 ..< draw_data.CmdLists.Size {
		draw_list := draw_data.CmdLists.Data[list_index]
		for cmd_index in 0 ..< draw_list.CmdBuffer.Size {
			cmd := &draw_list.CmdBuffer.Data[cmd_index]

			if cmd.UserCallback != nil {
				cmd.UserCallback(draw_list, cmd)
				continue
			}

			clip_min := cmd.ClipRect
			x := i32(clip_min.x)
			y := i32(clip_min.y)
			width := i32(clip_min.z - clip_min.x)
			height := i32(clip_min.w - clip_min.y)
			if width <= 0 || height <= 0 {
				continue
			}

			raylib.BeginScissorMode(x, y, width, height)
			rl.SetTexture(c.uint(cimgui.ImDrawCmd_GetTexID(cmd)))
			rl.Begin(rl.TRIANGLES)

			base_vertex := int(cmd.VtxOffset)
			index_offset := int(cmd.IdxOffset)
			for elem in 0 ..< int(cmd.ElemCount) {
				index := int(draw_list.IdxBuffer.Data[index_offset + elem]) + base_vertex
				vertex := draw_list.VtxBuffer.Data[index]
				rl.Color4ub(
					u8(vertex.col & 0xFF),
					u8((vertex.col >> 8) & 0xFF),
					u8((vertex.col >> 16) & 0xFF),
					u8((vertex.col >> 24) & 0xFF),
				)
				rl.TexCoord2f(vertex.uv.x, vertex.uv.y)
				rl.Vertex2f(vertex.pos.x, vertex.pos.y)
			}

			rl.End()
			raylib.EndScissorMode()
		}
	}

	rl.DrawRenderBatchActive()
	rl.SetTexture(0)

	// Restore the GL state raylib expects for its own drawing.
	rl.EnableDepthTest()
	rl.EnableBackfaceCulling()
	rl.SetBlendFactors(rl.SRC_ALPHA, rl.ONE_MINUS_SRC_ALPHA, rl.FUNC_ADD)
}

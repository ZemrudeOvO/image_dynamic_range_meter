// Image viewer built on the cimgui Odin bindings and the imgui_raylib backend.
//
// An external image file is decoded by raylib, uploaded as a GPU texture, and
// then drawn by Dear ImGui.  Dear ImGui never decodes image files itself: the
// application hands the renderer a backend texture id and the draw list samples
// that texture.
//
//     raylib.LoadImage(path)                    // decode on the CPU
//     raylib.LoadTextureFromImage(image)        // upload to the GPU
//     imgui.texture_ref(ImTextureID(tex.id))    // wrap the OpenGL texture id
//     ImDrawList_AddImage(draw_list, tex_ref, ...)
//
// The viewer supports a path on the command line, a path input + Load button,
// and file drag & drop.  Scroll zooms around the mouse, dragging pans, and a
// double-click fits the image to the window again.
package main

import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "vendor:raylib"

import imgui "bindings/cimgui"
import imgui_raylib "imgui_raylib"
import image_decode "image_decode"

DEFAULT_IMAGE :: "docs/sample.png"

MIN_ZOOM :: 0.02
MAX_ZOOM :: 32.0
ZOOM_STEP :: 1.25
WHEEL_ZOOM_STEP :: 1.15

// Pick_Target selects which of the two eyedropper samples the next click on
// the image fills in.
Pick_Target :: enum {
	None,
	A,
	B,
}

// Sample is one eyedropper reading, in image pixel coordinates.
Sample :: struct {
	set:   bool,
	x:     i32,
	y:     i32,
	color: raylib.Color,
}

Viewer :: struct {
	texture:  raylib.Texture2D, // zero while no image is loaded
	cpu_image: raylib.Image, // kept in RAM so pixel colors can be sampled
	cpu_image_from_decoder: bool, // CPU pixels owned by image_decode/stb_image
	image_w:  i32,
	image_h:  i32,
	path:     string, // owned copy of the loaded path
	path_buf: [1024]u8, // backing buffer of the path input
	error:    string, // owned error message, empty if none
	zoom:     f32, // image pixels -> screen pixels
	pan:      imgui.ImVec2, // image offset from the canvas center
	rotation: i32, // clockwise display rotation in degrees (0/90/180/270)
	fit:      bool, // true: recompute zoom to fit the canvas each frame
	linear:   bool, // bilinear filtering when true, nearest otherwise

	// Film stock setting, in EV (stops).  The whole black-to-white image range
	// is treated as this many EV for the measured-range percentage.
	film_dynamic_range: i32,

	sample_a:    Sample,
	sample_b:    Sample,
	pick_target: Pick_Target,
}

main :: proc() {
	raylib.SetConfigFlags({.WINDOW_RESIZABLE, .VSYNC_HINT})
	raylib.InitWindow(1280, 800, "Image Viewer - Odin + Dear ImGui + raylib")
	if !raylib.IsWindowReady() {
		fmt.eprintln("failed to create the raylib window")
		return
	}
	defer raylib.CloseWindow()

	viewer := Viewer {
		linear = true,
		zoom = 1,
		// Example color-negative film range; the user can change it in the UI.
		film_dynamic_range = 9,
	}
	defer destroy_viewer(&viewer)

	// Optional image path from the command line; otherwise show the bundled
	// example (only when it exists, so the empty state is reachable as well).
	if len(os.args) > 1 {
		load_image(&viewer, os.args[1])
	} else if os.exists(DEFAULT_IMAGE) {
		load_image(&viewer, DEFAULT_IMAGE)
	}

	if !imgui_raylib.init() {
		fmt.eprintln("failed to initialize the Dear ImGui backend")
		return
	}
	defer imgui_raylib.shutdown()

	// Keep the example self-contained: no imgui.ini next to the executable.
	imgui.get_io().IniFilename = nil

	for !raylib.WindowShouldClose() {
		raylib.BeginDrawing()
		raylib.ClearBackground(raylib.Color{16, 16, 20, 255})

		imgui_raylib.new_frame()

		// A file dropped onto the window replaces the current image.
		if raylib.IsFileDropped() {
			files := raylib.LoadDroppedFiles()
			if files.count > 0 && files.paths != nil && files.paths[0] != nil {
				path := strings.clone_from_cstring(files.paths[0], context.temp_allocator)
				load_image(&viewer, path)
			}
			raylib.UnloadDroppedFiles(files)
		}

		draw_viewer(&viewer)
		imgui_raylib.render()

		raylib.EndDrawing()

		// text()/textf()/input helpers allocate from the temporary allocator.
		free_all(context.temp_allocator)
	}
}

// free_cpu_image releases the CPU copy with the allocator that produced it:
// raylib for LoadImage(), the isolated stb_image wrapper for fallback images.
free_cpu_image :: proc(image: raylib.Image, from_decoder: bool) {
	if image.data == nil {
		return
	}
	if from_decoder {
		image_decode.free_pixels(image.data)
	} else {
		raylib.UnloadImage(image)
	}
}

// load_image decodes a file, uploads it as a GPU texture, and makes it the
// current image.  The previous texture is released only after the new one has
// been created, so a bad path keeps the old image on screen.
load_image :: proc(v: ^Viewer, path: string) -> bool {
	if path == "" {
		return set_error(v, "No image path given.")
	}
	// Show the attempted path even if loading fails, so it can be fixed.
	set_path_buffer(v, path)

	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	image: raylib.Image
	image_from_decoder := false

	// Prefer the isolated stb_image decoder: the linked raylib build may only
	// have the PNG decoder compiled in (the Homebrew bottle does), and stb
	// covers PNG/JPEG/BMP/TGA/GIF/PSD/HDR/PNM.  Keep raylib as a fallback for
	// any format stb does not know.
	width, height: c.int
	pixels := image_decode.load_rgba(cpath, &width, &height)
	if pixels != nil {
		image = raylib.Image {
			data = rawptr(pixels),
			width = width,
			height = height,
			mipmaps = 1,
			format = .UNCOMPRESSED_R8G8B8A8,
		}
		image_from_decoder = true
	} else {
		image = raylib.LoadImage(cpath)
		if image.data == nil {
			reason: string = "unknown error"
			if reason_c := image_decode.failure_reason(); reason_c != nil {
				reason = strings.clone_from_cstring(reason_c, context.temp_allocator)
			}
			return set_errorf(v, "Cannot load image file: {} ({})", path, reason)
		}
	}

	texture := raylib.LoadTextureFromImage(image)
	if texture.id == 0 {
		free_cpu_image(image, image_from_decoder)
		return set_errorf(v, "Cannot create a GPU texture for: {}", path)
	}
	raylib.SetTextureWrap(texture, .CLAMP)
	apply_filter(v, texture)

	new_path := strings.clone(path)

	// Replace the previous image only after the new one is fully ready.
	if v.texture.id != 0 {
		raylib.UnloadTexture(v.texture)
	}
	if v.cpu_image.data != nil {
		free_cpu_image(v.cpu_image, v.cpu_image_from_decoder)
	}
	v.texture = texture
	v.cpu_image = image
	v.cpu_image_from_decoder = image_from_decoder
	v.image_w = image.width
	v.image_h = image.height

	if v.path != "" {
		delete(v.path)
	}
	v.path = new_path

	v.fit = true
	v.zoom = 1
	v.pan = {0, 0}
	v.rotation = 0
	v.sample_a = {}
	v.sample_b = {}
	v.pick_target = .None
	clear_error(v)
	return true
}

// apply_filter pushes v.linear to the GPU texture object.
apply_filter :: proc(v: ^Viewer, texture: raylib.Texture2D) {
	if v.linear {
		raylib.SetTextureFilter(texture, .BILINEAR)
	} else {
		raylib.SetTextureFilter(texture, .POINT)
	}
}

// set_path_buffer mirrors an owned path into the editable input buffer.
set_path_buffer :: proc(v: ^Viewer, path: string) {
	n := min(len(path), len(v.path_buf) - 1)
	copy(v.path_buf[:n], path[:n])
	v.path_buf[n] = 0
}

// buffer_string returns the null-terminated contents of path_buf as a string.
buffer_string :: proc(buf: []u8) -> string {
	for b, i in buf {
		if b == 0 {
			return string(buf[:i])
		}
	}
	return string(buf)
}

clear_error :: proc(v: ^Viewer) {
	if v.error != "" {
		delete(v.error)
	}
	v.error = ""
}

set_error :: proc(v: ^Viewer, message: string) -> bool {
	clear_error(v)
	v.error = strings.clone(message)
	return false
}

set_errorf :: proc(v: ^Viewer, format: string, args: ..any) -> bool {
	clear_error(v)
	v.error = fmt.aprintf(format, ..args)
	return false
}

destroy_viewer :: proc(v: ^Viewer) {
	if v.texture.id != 0 {
		raylib.UnloadTexture(v.texture)
		v.texture = {}
	}
	if v.cpu_image.data != nil {
		free_cpu_image(v.cpu_image, v.cpu_image_from_decoder)
		v.cpu_image = {}
		v.cpu_image_from_decoder = false
	}
	if v.path != "" {
		delete(v.path)
		v.path = ""
	}
	clear_error(v)
}

// --- small ImVec2 helpers (Odin has no operator overloading for structs) ----

v2 :: proc(x, y: f32) -> imgui.ImVec2 {
	return {x, y}
}

v2_add :: proc(a, b: imgui.ImVec2) -> imgui.ImVec2 {
	return {a.x + b.x, a.y + b.y}
}

v2_sub :: proc(a, b: imgui.ImVec2) -> imgui.ImVec2 {
	return {a.x - b.x, a.y - b.y}
}

v2_scale :: proc(a: imgui.ImVec2, s: f32) -> imgui.ImVec2 {
	return {a.x * s, a.y * s}
}

// zoom_step zooms around the canvas center for the toolbar buttons.
zoom_step :: proc(v: ^Viewer, factor: f32) {
	v.fit = false
	v.zoom = clamp(v.zoom * factor, MIN_ZOOM, MAX_ZOOM)
}

// rotate_image turns the display by ±90 degrees.  The source pixels and the
// recorded sample coordinates stay untouched.
rotate_image :: proc(v: ^Viewer, degrees: i32) {
	v.rotation = (v.rotation + degrees + 360) % 360
}

// rotated_size is the on-screen size of the image after display rotation.
rotated_size :: proc(v: ^Viewer) -> (w, h: f32) {
	if v.rotation % 180 == 0 {
		return f32(v.image_w), f32(v.image_h)
	}
	return f32(v.image_h), f32(v.image_w)
}

// source_uv_to_display maps normalized source image coordinates to normalized
// display coordinates for the clockwise display rotation.
source_uv_to_display :: proc(rotation: i32, u, v: f32) -> (du, dv: f32) {
	switch rotation {
	case 90:
		return 1 - v, u
	case 180:
		return 1 - u, 1 - v
	case 270:
		return v, 1 - u
	case:
		return u, v
	}
}

// display_uv_to_source is the inverse mapping, used when sampling a click.
display_uv_to_source :: proc(rotation: i32, u, v: f32) -> (su, sv: f32) {
	switch rotation {
	case 90:
		return v, 1 - u
	case 180:
		return 1 - u, 1 - v
	case 270:
		return 1 - v, u
	case:
		return u, v
	}
}

// image_rect returns where the image is drawn on screen for a canvas center
// and scale.  Both sampling and drawing use the same mapping.
image_rect :: proc(v: ^Viewer, center: imgui.ImVec2, scale: f32) -> (p_min, p_max: imgui.ImVec2) {
	w, h := rotated_size(v)
	size := v2(w * scale, h * scale)
	p_min = v2_sub(v2_add(center, v.pan), v2_scale(size, 0.5))
	p_max = v2_add(p_min, size)
	return
}

point_in_rect :: proc(p, p_min, p_max: imgui.ImVec2) -> bool {
	return p.x >= p_min.x && p.x < p_max.x && p.y >= p_min.y && p.y < p_max.y
}

// sample_image converts a screen position into image pixel coordinates and
// reads that pixel from the CPU copy of the image.  Colors therefore come from
// the original file, not from the (possibly filtered/scaled) screen output.
sample_image :: proc(v: ^Viewer, target: Pick_Target, mouse: imgui.ImVec2, p_min: imgui.ImVec2, scale: f32) {
	display_w, display_h := rotated_size(v)
	if v.cpu_image.data == nil || scale <= 0 || display_w <= 0 || display_h <= 0 {
		return
	}

	du := (mouse.x - p_min.x) / (display_w * scale)
	dv := (mouse.y - p_min.y) / (display_h * scale)
	if du < 0 || du >= 1 || dv < 0 || dv >= 1 {
		return
	}

	su, sv := display_uv_to_source(v.rotation, du, dv)
	x := i32(su * f32(v.image_w))
	y := i32(sv * f32(v.image_h))
	x = clamp(x, 0, v.image_w - 1)
	y = clamp(y, 0, v.image_h - 1)

	sample := Sample {
		set   = true,
		x     = x,
		y     = y,
		color = raylib.GetImageColor(v.cpu_image, x, y),
	}
	switch target {
	case .A:
		v.sample_a = sample
	case .B:
		v.sample_b = sample
	case .None:
	}
	v.pick_target = .None
}

// rec709_luma converts a sampled color to the Rec.709 luma signal (0..1,
// i.e. normalized IRE) and then to relative linear luminance.
//
// The RGB channels are gamma-encoded, so luma is weighted in signal space:
// Y' = 0.2126 R' + 0.7152 G' + 0.0722 B'.  That Y' is the "709 IRE" value;
// applying the inverse Rec.709 OETF turns it into linear light.
rec709_luma :: proc(c: raylib.Color) -> (ire, linear: f32) {
	r := f32(c.r) / 255.0
	g := f32(c.g) / 255.0
	b := f32(c.b) / 255.0
	ire = 0.2126*r + 0.7152*g + 0.0722*b
	linear = rec709_ire_to_linear(ire)
	return
}

// rec709_ire_to_linear inverts the Rec.709 OETF:
//
//	L = V / 4.5                                  for V < 0.081
//	L = ((V + 0.099) / 1.099) ** (1 / 0.45)      otherwise
//
// Reference points: 0.7 -> 0.4924, 0.42 -> 0.1888.
rec709_ire_to_linear :: proc(ire: f32) -> f32 {
	if ire < 0.081 {
		return ire / 4.5
	}
	return math.pow((ire + 0.099) / 1.099, f32(1.0 / 0.45))
}

// rec709_linear_luminance is the relative linear-light luminance of a color.
// Light ratio = brighter / darker uses these values, not the IRE values.
rec709_linear_luminance :: proc(c: raylib.Color) -> f32 {
	_, linear := rec709_luma(c)
	return linear
}

// --- UI --------------------------------------------------------------------

draw_viewer :: proc(v: ^Viewer) {
	io := imgui.get_io()

	// A single borderless window that covers the whole raylib window.
	imgui.igSetNextWindowPos(v2(0, 0), imgui.ImGuiCond_Always, v2(0, 0))
	imgui.igSetNextWindowSize(io.DisplaySize, imgui.ImGuiCond_Always)
	imgui.igPushStyleVar_Float(imgui.ImGuiStyleVar_WindowRounding, 0)
	imgui.igPushStyleVar_Vec2(imgui.ImGuiStyleVar_WindowPadding, v2(12, 10))

	flags := imgui.ImGuiWindowFlags_NoTitleBar |
		imgui.ImGuiWindowFlags_NoResize |
		imgui.ImGuiWindowFlags_NoMove |
		imgui.ImGuiWindowFlags_NoCollapse |
		imgui.ImGuiWindowFlags_NoScrollbar |
		imgui.ImGuiWindowFlags_NoScrollWithMouse |
		imgui.ImGuiWindowFlags_NoBringToFrontOnFocus |
		imgui.ImGuiWindowFlags_NoNavFocus |
		imgui.ImGuiWindowFlags_NoSavedSettings
	if imgui.igBegin("##viewer", nil, flags) {
		draw_toolbar(v)
		draw_canvas(v)
	}
	imgui.igEnd()

	imgui.igPopStyleVar(2)
}

// draw_sample_row renders one eyedropper target: the pick toggle, a color
// swatch, and the sampled RGB value and pixel coordinate.
draw_sample_row :: proc(
	v: ^Viewer,
	target: Pick_Target,
	title: string,
	pick_label: cstring,
	swatch_id: cstring,
	sample: Sample,
	can_pick: bool,
) {
	imgui.igAlignTextToFramePadding()
	imgui.text(title)
	imgui.igSameLine(0, 10)

	armed := v.pick_target == target
	label := pick_label
	if armed {
		label = "Cancel"
		imgui.igPushStyleColor_Vec4(imgui.ImGuiCol_Button, imgui.vec4(0.24, 0.42, 0.78, 1.0))
	}
	imgui.igBeginDisabled(!can_pick)
	if imgui.igButton(label, v2(92, 0)) {
		v.pick_target = armed ? .None : target
	}
	imgui.igEndDisabled()
	if armed {
		imgui.igPopStyleColor(1)
	}

	imgui.igSameLine(0, 6)
	imgui.igBeginDisabled(!can_pick)
	// A hand-drawn swatch (rather than igColorButton) keeps the sampled color
	// exact and works on a plain draw list in this backend.
	if imgui.igInvisibleButton(swatch_id, v2(22, 22), imgui.ImGuiButtonFlags_None) {
		v.pick_target = target
	}
	swatch_min := imgui.igGetItemRectMin()
	swatch_max := imgui.igGetItemRectMax()
	swatch_fill := imgui.color_u32(40, 40, 45, 255)
	if sample.set {
		swatch_fill = imgui.color_u32(sample.color.r, sample.color.g, sample.color.b, 255)
	}
	imgui.ImDrawList_AddRectFilled(
		imgui.igGetWindowDrawList(),
		swatch_min,
		swatch_max,
		swatch_fill,
		3,
		imgui.ImDrawFlags_None,
	)
	imgui.ImDrawList_AddRect(
		imgui.igGetWindowDrawList(),
		swatch_min,
		swatch_max,
		imgui.color_u32(255, 255, 255, 70),
		3,
		1,
		imgui.ImDrawFlags_None,
	)
	imgui.igEndDisabled()

	imgui.igSameLine(0, 10)
	if sample.set {
		c := sample.color
		details_x := imgui.igGetCursorPosX()
		imgui.textf(
			"#{:02X}{:02X}{:02X}   R {}  G {}  B {}   at ({}, {})",
			c.r, c.g, c.b, c.r, c.g, c.b, sample.x, sample.y,
		)

		ire, linear := rec709_luma(c)
		gray8 := int(ire * 255.0 + 0.5)
		imgui.igSetCursorPosX(details_x)
		imgui.textf(
			"Rec.709  gray {}/255   IRE {:.3f} ({:.1f}%%)   ->   linear {:.3f}",
			gray8, ire, ire * 100, linear,
		)
	} else {
		imgui.text("not sampled")
	}
}

// draw_sample_marker draws the A/B ring and label on top of the image.
draw_sample_marker :: proc(
	v: ^Viewer,
	draw_list: ^imgui.ImDrawList,
	p_min: imgui.ImVec2,
	scale: f32,
	sample: Sample,
	label: cstring,
) {
	if !sample.set || v.image_w <= 0 || v.image_h <= 0 {
		return
	}

	display_w, display_h := rotated_size(v)
	su := (f32(sample.x) + 0.5) / f32(v.image_w)
	sv := (f32(sample.y) + 0.5) / f32(v.image_h)
	du, dv := source_uv_to_display(v.rotation, su, sv)
	pos := v2(
		p_min.x + du * display_w * scale,
		p_min.y + dv * display_h * scale,
	)
	c := sample.color
	imgui.ImDrawList_AddCircleFilled(draw_list, pos, 4, imgui.color_u32(c.r, c.g, c.b, 255), 12)
	imgui.ImDrawList_AddCircle(draw_list, pos, 8, imgui.color_u32(0, 0, 0, 220), 16, 3, imgui.ImDrawFlags_None)
	imgui.ImDrawList_AddCircle(draw_list, pos, 8, imgui.color_u32(255, 255, 255, 255), 16, 1.25, imgui.ImDrawFlags_None)

	label_pos := v2(pos.x + 10, pos.y - 9)
	imgui.ImDrawList_AddText_Vec2(
		draw_list,
		v2(label_pos.x + 1, label_pos.y + 1),
		imgui.color_u32(0, 0, 0, 230),
		label,
		nil,
	)
	imgui.ImDrawList_AddText_Vec2(
		draw_list,
		label_pos,
		imgui.color_u32(255, 255, 255, 255),
		label,
		nil,
	)
}

// readonly_field shows a computed value in a selectable, read-only input
// control instead of drawing it as plain text.
readonly_field :: proc(id: cstring, value: string, width: f32) {
	buf: [64]u8
	n := min(len(value), len(buf) - 1)
	copy(buf[:n], value[:n])
	buf[n] = 0

	imgui.igSetNextItemWidth(width)
	imgui.igInputText(
		id,
		raw_data(buf[:]),
		uintptr(len(buf)),
		imgui.ImGuiInputTextFlags_ReadOnly,
		nil,
		nil,
	)
}

// metric draws a label followed by a read-only value field.
metric :: proc(label: string, id: cstring, value: string, width: f32) {
	imgui.igAlignTextToFramePadding()
	imgui.text(label)
	imgui.igSameLine(0, 6)
	readonly_field(id, value, width)
}

// draw_light_metrics shows the measured light ratio, its EV value, the light
// ratio derived from that EV (2^EV), and the fraction of the film range used.
draw_light_metrics :: proc(v: ^Viewer) {
	a := rec709_linear_luminance(v.sample_a.color)
	b := rec709_linear_luminance(v.sample_b.color)

	bright, dark := a, b
	bright_name := "A"
	if b > a {
		bright, dark = b, a
		bright_name = "B"
	}

	film_ev := f32(v.film_dynamic_range)

	ratio_label := "Light ratio"
	ratio_text := "n/a"
	ev_text := "n/a"
	ev_ratio_text := "n/a"
	pct_text := "n/a"

	switch {
	case a <= 0 && b <= 0:
		ratio_label = "Light ratio (both black)"
	case dark <= 0:
		ratio_label = fmt.tprintf("Light ratio ({} is brighter)", bright_name)
		ratio_text = "inf:1"
		ev_text = "inf EV"
		ev_ratio_text = "inf:1"
	case:
		ratio := bright / dark
		ev := math.log2(ratio)
		ev_ratio := math.pow(f32(2.0), ev)

		ratio_text = fmt.tprintf("{:.2f}:1", ratio)
		ev_text = fmt.tprintf("{:.2f} EV", ev)
		ev_ratio_text = fmt.tprintf("{:.2f}:1", ev_ratio)
		if a == b {
			ratio_label = "Light ratio (equal)"
		} else {
			ratio_label = fmt.tprintf("Light ratio ({} is brighter)", bright_name)
		}
		if film_ev > 0 {
			pct_text = fmt.tprintf("{:.1f}%%", ev / film_ev * 100)
		}
	}

	metric(ratio_label, "##light_ratio_value", ratio_text, 112)
	imgui.igSameLine(0, 18)
	metric("EV", "##ev_value", ev_text, 92)
	imgui.igSameLine(0, 18)
	metric("Power(2, EV)", "##ev_ratio_value", ev_ratio_text, 108)
	imgui.igSameLine(0, 18)
	metric("Film range used", "##film_range_pct", pct_text, 92)
}

draw_toolbar :: proc(v: ^Viewer) {
	// Row 1: editable path + Load.
	row_width := imgui.igGetContentRegionAvail().x
	imgui.igSetNextItemWidth(max(row_width - 86, 120))
	enter_pressed := imgui.igInputTextWithHint(
		"##path",
		"Path to an image file (PNG, JPG, BMP, TGA, ...)",
		raw_data(v.path_buf[:]),
		uintptr(len(v.path_buf)),
		imgui.ImGuiInputTextFlags_EnterReturnsTrue,
		nil,
		nil,
	)
	imgui.igSameLine(0, 6)
	load_clicked := imgui.igButton("Load", v2(74, 0))
	if enter_pressed || load_clicked {
		load_image(v, buffer_string(v.path_buf[:]))
	}

	imgui.igSpacing()

	// Row 2: view controls.  No image -> no meaningful zoom/pan.
	imgui.igBeginDisabled(v.texture.id == 0)

	if imgui.igButton("Fit", v2(54, 0)) {
		v.fit = true
		v.pan = {0, 0}
	}
	imgui.igSameLine(0, 4)
	if imgui.igButton("1:1", v2(54, 0)) {
		v.fit = false
		v.zoom = 1
		v.pan = {0, 0}
	}
	imgui.igSameLine(0, 4)
	if imgui.igButton("Rotate L", v2(78, 0)) {
		rotate_image(v, -90)
	}
	imgui.igSameLine(0, 4)
	if imgui.igButton("Rotate R", v2(78, 0)) {
		rotate_image(v, 90)
	}
	imgui.igSameLine(0, 4)
	if imgui.igButton("-", v2(28, 0)) {
		zoom_step(v, 1 / ZOOM_STEP)
	}
	imgui.igSameLine(0, 4)
	if imgui.igButton("+", v2(28, 0)) {
		zoom_step(v, ZOOM_STEP)
	}
	imgui.igSameLine(0, 8)
	imgui.igSetNextItemWidth(220)
	if imgui.igSliderFloat("##zoom", &v.zoom, MIN_ZOOM, MAX_ZOOM, "%.2fx", imgui.ImGuiSliderFlags_Logarithmic) {
		v.fit = false
	}

	imgui.igEndDisabled()

	imgui.igSameLine(0, 12)
	if imgui.igCheckbox("Bilinear filter", &v.linear) && v.texture.id != 0 {
		apply_filter(v, v.texture)
	}

	if v.texture.id != 0 {
		imgui.igSameLine(0, 18)
		zoom_text := v.fit ? "fit" : "manual"
		if v.rotation != 0 {
			imgui.textf("{} x {} px, {} zoom, rot {} deg", v.image_w, v.image_h, zoom_text, v.rotation)
		} else {
			imgui.textf("{} x {} px, {} zoom", v.image_w, v.image_h, zoom_text)
		}
	}

	imgui.igSpacing()

	// Film setting and the two eyedropper samples.
	imgui.igAlignTextToFramePadding()
	imgui.text("Film dynamic range (EV):")
	imgui.igSameLine(0, 8)
	imgui.igSetNextItemWidth(110)
	if imgui.igInputInt(
		"##film_dynamic_range",
		&v.film_dynamic_range,
		1,
		5,
		imgui.ImGuiInputTextFlags_None,
	) {
		v.film_dynamic_range = max(v.film_dynamic_range, 0)
	}

	imgui.igSameLine(0, 16)
	imgui.igBeginDisabled(!v.sample_a.set && !v.sample_b.set)
	if imgui.igButton("Clear samples", v2(130, 0)) {
		v.sample_a = {}
		v.sample_b = {}
		v.pick_target = .None
	}
	imgui.igEndDisabled()

	can_pick := v.texture.id != 0
	draw_sample_row(v, .A, "Sample A", "Pick A", "##swatch_a", v.sample_a, can_pick)
	draw_sample_row(v, .B, "Sample B", "Pick B", "##swatch_b", v.sample_b, can_pick)

	if v.sample_a.set && v.sample_b.set {
		imgui.igSpacing()
		draw_light_metrics(v)
	}

	if v.error != "" {
		// The varargs-free igTextColored0 wrapper is not built into libcimgui
		// (CIMGUI_VARGS0 is off), so tint the regular text helper instead.
		imgui.igPushStyleColor_Vec4(imgui.ImGuiCol_Text, imgui.vec4(1.0, 0.42, 0.42, 1.0))
		imgui.text(v.error)
		imgui.igPopStyleColor(1)
	}
}

draw_canvas :: proc(v: ^Viewer) {
	io := imgui.get_io()

	avail := imgui.igGetContentRegionAvail()
	status_height := imgui.igGetTextLineHeightWithSpacing()
	canvas_height := max(avail.y - status_height, 80)

	child_flags := imgui.ImGuiWindowFlags_NoScrollbar | imgui.ImGuiWindowFlags_NoScrollWithMouse
	imgui.igBeginChild_Str(
		"##canvas",
		v2(avail.x, canvas_height),
		imgui.ImGuiChildFlags_None,
		child_flags,
	)

	// The child window clips the image; the invisible button captures
	// mouse drags and tells us when the pointer is over the canvas.
	canvas_pos := imgui.igGetCursorScreenPos()
	canvas_size := imgui.igGetContentRegionAvail()
	imgui.igInvisibleButton(
		"##canvas_input",
		canvas_size,
		imgui.ImGuiButtonFlags_MouseButtonLeft | imgui.ImGuiButtonFlags_MouseButtonMiddle,
	)
	hovered := imgui.igIsItemHovered(imgui.ImGuiHoveredFlags_None)
	active := imgui.igIsItemActive()
	draw_list := imgui.igGetWindowDrawList()
	center := v2_add(canvas_pos, v2_scale(canvas_size, 0.5))

	// "Fit" recomputes the scale every frame, so resizing the window keeps the
	// image fitted.  v.zoom mirrors the effective scale for the toolbar.
	fit_scale := f32(1)
	if v.image_w > 0 && v.image_h > 0 {
		display_w, display_h := rotated_size(v)
		fit_scale = min(canvas_size.x / display_w, canvas_size.y / display_h)
		fit_scale = clamp(fit_scale, MIN_ZOOM, MAX_ZOOM)
	}
	if v.fit {
		v.zoom = fit_scale
		v.pan = {0, 0}
	}

	// Geometry as currently drawn, used to hit-test eyedropper clicks before
	// zoom/pan handling for this frame changes it.
	pre_min, pre_max := image_rect(v, center, v.zoom)

	picked := false
	if v.texture.id != 0 {
		if hovered && v.pick_target != .None &&
		   imgui.igIsMouseClicked_Bool(imgui.ImGuiMouseButton_Left, false) {
			if point_in_rect(io.MousePos, pre_min, pre_max) {
				sample_image(v, v.pick_target, io.MousePos, pre_min, v.zoom)
				picked = true
			}
		}

		if hovered && imgui.igIsMouseClicked_Bool(imgui.ImGuiMouseButton_Right, false) {
			v.pick_target = .None
		}

		if hovered && io.MouseWheel != 0 {
			// Zoom around the point under the mouse: the image point below the
			// cursor must stay below the cursor after the scale change.
			old_zoom := v.zoom
			new_zoom := clamp(
				old_zoom * math.pow(f32(WHEEL_ZOOM_STEP), io.MouseWheel),
				MIN_ZOOM,
				MAX_ZOOM,
			)
			k := new_zoom / old_zoom
			anchor := v2_sub(io.MousePos, center)
			v.pan = v2_add(v2_scale(v.pan, k), v2_scale(anchor, 1 - k))
			v.zoom = new_zoom
			v.fit = false
		}

		if !picked && hovered && imgui.igIsMouseDoubleClicked_Nil(imgui.ImGuiMouseButton_Left) {
			v.fit = true
			v.pan = {0, 0}
			v.zoom = fit_scale
		}

		// While arming the eyedropper, left-drag does not pan; middle-drag still
		// does.  A sampling click must not also move the image.
		if active && !picked {
			pan_middle := imgui.igIsMouseDragging(imgui.ImGuiMouseButton_Middle, 0)
			pan_left :=
				v.pick_target == .None && imgui.igIsMouseDragging(imgui.ImGuiMouseButton_Left, 0)
			if pan_middle || pan_left {
				v.pan = v2_add(v.pan, io.MouseDelta)
				v.fit = false
			}
		}
	}

	// Recompute after zoom/pan changes so drawing follows the input this frame.
	scale := v.zoom
	p_min, p_max := image_rect(v, center, scale)

	// Canvas background.
	imgui.ImDrawList_AddRectFilled(
		draw_list,
		canvas_pos,
		v2_add(canvas_pos, canvas_size),
		imgui.color_u32(22, 22, 27, 255),
		4,
		imgui.ImDrawFlags_None,
	)

	if v.texture.id != 0 {
		tex_ref := imgui.texture_ref(imgui.ImTextureID(v.texture.id))
		imgui.ImDrawList_PushClipRect(draw_list, canvas_pos, v2_add(canvas_pos, canvas_size), true)

		// Map each display corner back to the source UV so the quad shows the
		// image rotated by v.rotation.  The source pixel data is never modified.
		tl_u, tl_v := display_uv_to_source(v.rotation, 0, 0)
		tr_u, tr_v := display_uv_to_source(v.rotation, 1, 0)
		br_u, br_v := display_uv_to_source(v.rotation, 1, 1)
		bl_u, bl_v := display_uv_to_source(v.rotation, 0, 1)
		imgui.ImDrawList_AddImageQuad(
			draw_list,
			tex_ref,
			p_min,
			v2(p_max.x, p_min.y),
			p_max,
			v2(p_min.x, p_max.y),
			v2(tl_u, tl_v),
			v2(tr_u, tr_v),
			v2(br_u, br_v),
			v2(bl_u, bl_v),
			imgui.color_u32(255, 255, 255, 255),
		)
		imgui.ImDrawList_AddRect(
			draw_list,
			p_min,
			p_max,
			imgui.color_u32(255, 255, 255, 28),
			0,
			1,
			imgui.ImDrawFlags_None,
		)
		draw_sample_marker(v, draw_list, p_min, scale, v.sample_a, "A")
		draw_sample_marker(v, draw_list, p_min, scale, v.sample_b, "B")
		imgui.ImDrawList_PopClipRect(draw_list)
	} else {
		hint: cstring = "Drop an image file here, or enter a path above and press Enter"
		hint_size := imgui.igCalcTextSize(hint, nil, true, -1)
		hint_pos := v2_sub(center, v2_scale(hint_size, 0.5))
		imgui.ImDrawList_AddText_Vec2(
			draw_list,
			hint_pos,
			imgui.color_u32(150, 150, 160, 255),
			hint,
			nil,
		)
	}

	imgui.igEndChild()

	// Status line.
	if v.pick_target != .None {
		target_name := v.pick_target == .A ? "A" : "B"
		imgui.textf(
			"Click the image to sample {}. Right-click or Cancel cancels.",
			target_name,
		)
	} else if v.texture.id != 0 {
		imgui.textf(
			"{}  |  {} x {} px  |  {:.0f}%%",
			v.path,
			v.image_w,
			v.image_h,
			v.zoom * 100,
		)
	} else if v.error == "" {
		imgui.text("No image loaded.")
	}
}

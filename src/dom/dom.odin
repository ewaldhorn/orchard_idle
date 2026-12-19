// The Odin side of the DOM support provided by web/bridge.js. Can look a bit intimidating at first,
// but basically it's just wrappers that allow us to call into JS-provided functions from our
// Odin procedures. Does some light sanity checking, but proper testing is advised.
package dom

// ------------------------------------------------------------------------------------------------
//                                                                                          GLOBALS
// Handle references a live JS object in bridge.js (0 is INVALID).
Handle :: distinct u32

// Returned when a DOM lookup fails or a global is not found.
INVALID :: Handle(0)

// Root browser handles initialized by init().
document: Handle = INVALID
window: Handle = INVALID

// Scratch buffer used by get() to avoid heap allocations on property reads.
// I think 2k characters are enough, but if you write a different game, you might need more.
@(private)
scratch: [2048]u8

// ------------------------------------------------------------------------------------------------
// Foreign functions implemented by `importObject.dom_env` in web/bridge.js.
// Every procedure uses the "contextless" calling convention, just be aware of that, since the
// JavaScript side doesn't know about Odin's context property, we can't send it along.
foreign import dom_env "dom_env"

// We don't use a lot of JavaScript side calls, these are sufficient to drive the UI.
@(default_calling_convention = "contextless") // this is really important
foreign dom_env {
	dom_get_global            :: proc(name: string) -> Handle ---
	dom_release_handle        :: proc(h: Handle) ---
	dom_now                   :: proc() -> f64 ---

	dom_create_element        :: proc(tag: string) -> Handle ---
	dom_append_child          :: proc(parent, child: Handle) ---
	dom_get_element_by_id     :: proc(id: string) -> Handle ---
	dom_set_property_str      :: proc(elem: Handle, key, value: string) ---
	dom_get_property_str      :: proc(elem: Handle, key: string, buf: []byte) -> int ---
	dom_set_property_bool     :: proc(elem: Handle, key: string, value: bool) ---
	dom_class_list_add        :: proc(elem: Handle, class_name: string) ---
	dom_class_list_remove     :: proc(elem: Handle, class_name: string) ---
	dom_set_style             :: proc(elem: Handle, prop, value: string) ---

	dom_add_event_listener    :: proc(elem: Handle, event: string, cb_id: u32) ---
	dom_start_animation_loop  :: proc(cb_id: u32) ---
	dom_stop_animation_loop   :: proc(cb_id: u32) ---

	dom_local_storage_get_item :: proc(key: string, buf: []byte) -> int ---
	dom_local_storage_set_item :: proc(key, value: string) ---
}

// ------------------------------------------------------------------------------------------------
// init sets the global document and window handles, called once during startup.
init :: proc "contextless" () {
	document = dom_get_global("document")
	window = dom_get_global("window")
}

// ------------------------------------------------------------------------------------------------
// now returns the milliseconds from browser performance.now().
now :: proc "contextless" () -> f64 {
	return dom_now()
}

// ------------------------------------------------------------------------------------------------
// is_valid reports whether `h` points to a non null JS handle.
is_valid :: proc "contextless" (h: Handle) -> bool {
	return h != INVALID
}

// ------------------------------------------------------------------------------------------------
// release returns a handle slot to the JS free list in bridge.js.
release :: proc "contextless" (h: Handle) {
	dom_release_handle(h)
}

// ------------------------------------------------------------------------------------------------
// get reads a string property into the shared scratch buffer.
// Copy the returned slice before calling get() again, or it will get overwritten.
// This works because we don't have worker threads to worry about.
get :: proc "contextless" (h: Handle, key: string) -> string {
	n := dom_get_property_str(h, key, scratch[:])
	if n <= 0 {
		return ""
	}
	return string(scratch[:min(n, len(scratch))])
}

// ------------------------------------------------------------------------------------------------
// set assigns a string property (such as "textContent" or "className") on `h`.
// This is a bit lose, but it does mean we needs far less bridge procedures, so I think it's an
// acceptable balance for this type of game. You could create dedicated procedures with sanity
// checks, but I didn't feel it's worth it here.
set :: proc "contextless" (h: Handle, key, value: string) {
	dom_set_property_str(h, key, value)
}

// ------------------------------------------------------------------------------------------------
// set_bool assigns a boolean property (such as "disabled") on `h`.
// Again, one could argue that you need dedicated procedures, and for some use-cases that might be
// the better way, I just didn't feel like all that extra overhead.
set_bool :: proc "contextless" (h: Handle, key: string, value: bool) {
	dom_set_property_bool(h, key, value)
}

// ------------------------------------------------------------------------------------------------
// set_style assigns an inline CSS property (`el.style[prop] = value`) on `h`.
// Like before, this is a trade-off between convenience and safety. Consider this comment to apply
// to the rest of the procedures as well.
set_style :: proc "contextless" (h: Handle, prop, value: string) {
	dom_set_style(h, prop, value)
}

// ------------------------------------------------------------------------------------------------
// add_class adds `class_name` to `h.classList`.
add_class :: proc "contextless" (h: Handle, class_name: string) {
	dom_class_list_add(h, class_name)
}

// ------------------------------------------------------------------------------------------------
// remove_class removes `class_name` from `h.classList`.
remove_class :: proc "contextless" (h: Handle, class_name: string) {
	dom_class_list_remove(h, class_name)
}

// ------------------------------------------------------------------------------------------------
// create_element creates a new DOM element (`document.createElement(tag)`) and returns its handle.
// This element hasn't been attached to anything yet, you have to do that in a next step.
create_element :: proc "contextless" (tag: string) -> Handle {
	return dom_create_element(tag)
}

// ------------------------------------------------------------------------------------------------
// append_child appends `child` as the last child of `parent`.
append_child :: proc "contextless" (parent, child: Handle) {
	dom_append_child(parent, child)
}

// ------------------------------------------------------------------------------------------------
// get_element_by_id looks up an element by DOM ID, returning INVALID if missing.
get_element_by_id :: proc "contextless" (id: string) -> Handle {
	return dom_get_element_by_id(id)
}

// ------------------------------------------------------------------------------------------------
// add_event_listener attaches a DOM event callback dispatched as app_invoke_callback(cb_id).
// This is probably not as clean as it could be, but it works well-enough for me right now. There
// are plans to revist this in some future project, I have some ideas.
add_event_listener :: proc "contextless" (elem: Handle, event: string, cb_id: u32) {
	dom_add_event_listener(elem, event, cb_id)
}

// ------------------------------------------------------------------------------------------------
// start_animation_loop starts a requestAnimationFrame loop invoking app_invoke_callback(cb_id).
start_animation_loop :: proc "contextless" (cb_id: u32) {
	dom_start_animation_loop(cb_id)
}

// ------------------------------------------------------------------------------------------------
// stop_animation_loop cancels an active requestAnimationFrame loop registered for `cb_id`.
stop_animation_loop :: proc "contextless" (cb_id: u32) {
	dom_stop_animation_loop(cb_id)
}

// ------------------------------------------------------------------------------------------------
// local_storage_get_item_into reads a localStorage value directly into `buf` without heap allocation.
// The caller owns buf, so we don't have to worry about memory here. I try to follow that pattern
// where I can, where procedures that absolutely don't need to manage memory, just don't.
local_storage_get_item_into :: proc "contextless" (key: string, buf: []u8) -> (value: string, ok: bool) {
	n := dom_local_storage_get_item(key, buf)
	if n < 0 {
		return "", false
	}
	return string(buf[:min(n, len(buf))]), true
}

// ------------------------------------------------------------------------------------------------
// local_storage_set_item writes a UTF8 string value to browser localStorage under `key`.
local_storage_set_item :: proc "contextless" (key, value: string) {
	dom_local_storage_set_item(key, value)
}

## Optional live rear-camera passthrough backdrop ("see-through glass" mode).
##
## Off by default so launch has zero camera permission prompts and zero battery overhead.
## When toggled ON, starts Godot's CameraServer, prefers the rear camera on mobile
## (falling back to the first webcam on macOS/desktop), binds RGB or YCbCr CameraTextures,
## and lets glass_vessel.gdshader refract the live real-world background automatically.
extends MeshInstance3D

signal passthrough_changed(enabled: bool, status: String)

const StateStore := preload("res://scripts/state_store.gd")

var _enabled := false
var _active_feed: CameraFeed
var _feed_index := 0
var _saved_lens_index := -1
var _tex_y: CameraTexture
var _tex_cbcr: CameraTexture
var _bound_datatype: int = -1
var _frames_received := 0
var _wait_timer := 0.0
var _retried_session := false
var _aspect_synced := false
var _status := "Off"
var _debug_info := ""


func _ready() -> void:
	visible = false
	_fit_quad_to_frustum()
	if not CameraServer.camera_feed_added.is_connected(_on_feed_added):
		CameraServer.camera_feed_added.connect(_on_feed_added)
	if not CameraServer.camera_feed_removed.is_connected(_on_feed_removed):
		CameraServer.camera_feed_removed.connect(_on_feed_removed)
	# Restore camera passthrough preference only if Pro is unlocked and the user previously turned it on.
	if DisplayServer.get_name() != "headless":
		var data := StateStore.load_state()
		_saved_lens_index = int(data.get("camera_lens_index", -1))
		if bool(data.get("pro_unlocked", false)) and bool(data.get("camera_enabled", false)):
			call_deferred("set_enabled", true)


func _fit_quad_to_frustum() -> void:
	# Match CameraBackdrop quad exactly to the Camera3D frustum at z = -0.55 (fov=26, KEEP_WIDTH, cam_z=2.18)
	# so 100% of the camera feed's horizontal FOV is visible without extra crop/zoom.
	var vp := get_viewport().get_visible_rect().size
	if vp.x <= 0.0 or vp.y <= 0.0:
		return
	var cam := get_viewport().get_camera_3d()
	var dist := 2.73
	var hfov_rad := deg_to_rad(26.0)
	if cam:
		dist = absf(cam.global_position.z - global_position.z)
		hfov_rad = deg_to_rad(cam.fov)
	var w := 2.0 * dist * tan(hfov_rad * 0.5) * 1.01
	var h := w * (vp.y / vp.x)
	if mesh is QuadMesh:
		(mesh as QuadMesh).size = Vector2(w, h)


func _notification(what: int) -> void:
	# iOS fires APPLICATION_FOCUS_IN the instant the camera permission dialog dismisses.
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and _enabled and _active_feed != null and _frames_received < 2:
		_wait_timer = 0.0
		_active_feed.set_active(false)
		_active_feed.set_active(true)


func _process(delta: float) -> void:
	if not _enabled:
		return
	# Retry attaching once iOS finishes granting camera permission and populates feeds.
	if _active_feed == null:
		_attach_best_feed()
		return
	# While waiting for first-launch permission or AVFoundation warm-up, gently retry every 0.75s
	# until real frames arrive (so you never have to tap Camera twice).
	if _frames_received < 2:
		_wait_timer += delta
		if _wait_timer > 0.75:
			_wait_timer = 0.0
			_active_feed.set_active(false)
			_active_feed.set_active(true)
		return
	# Bind textures once real frames are flowing and datatype is valid.
	var dt := _active_feed.get_datatype()
	if dt != CameraFeed.FEED_NOIMAGE and dt != _bound_datatype:
		_bind_textures(dt)
	# Keep feed_transform in sync (iOS can update rotation after first frame).
	var mat := material_override as ShaderMaterial
	if mat:
		var xform: Transform2D = _active_feed.feed_transform
		mat.set_shader_parameter("feed_x", xform.x)
		mat.set_shader_parameter("feed_y", xform.y)
		mat.set_shader_parameter("feed_origin", xform.origin)

	# Once texture dimensions are known, compute exact minimal aspect-fill UV scale (no over-zoom).
	if not _aspect_synced and _tex_y != null:
		var tsize := _tex_y.get_size()
		if tsize.x > 16.0 and tsize.y > 16.0:
			_sync_uv_scale(tsize)


func _exit_tree() -> void:
	# Release camera hardware cleanly without overwriting the user's saved camera_enabled preference.
	_stop_feed()
	CameraServer.monitoring_feeds = false


func is_enabled() -> bool:
	return _enabled


func status_text() -> String:
	return _status


func debug_info() -> String:
	return _debug_info


func cycle_lens() -> void:
	var feeds := CameraServer.feeds()
	if not _enabled or feeds.size() <= 1:
		return
	_feed_index = (_feed_index + 1) % feeds.size()
	_saved_lens_index = _feed_index
	_save_camera_pref()
	_activate_feed(feeds[_feed_index])


func toggle() -> bool:
	set_enabled(not _enabled)
	return _enabled


func _save_camera_pref() -> void:
	if DisplayServer.get_name() != "headless":
		StateStore.save_state({
			"camera_enabled": _enabled,
			"camera_lens_index": _saved_lens_index,
		})


func set_enabled(enable: bool) -> void:
	if _enabled == enable:
		return
	_enabled = enable
	_save_camera_pref()

	if not _enabled:
		_stop_feed()
		CameraServer.monitoring_feeds = false
		visible = false
		_status = "Off"
		passthrough_changed.emit(false, _status)
		return

	# Headless runs have no camera hardware.
	if DisplayServer.get_name() == "headless":
		_status = "Unavailable"
		visible = false
		passthrough_changed.emit(true, _status)
		return

	_status = "Starting..."
	CameraServer.monitoring_feeds = true
	if not _attach_best_feed():
		# Feeds may arrive asynchronously right after permission is granted.
		passthrough_changed.emit(true, _status)


func _on_feed_added(_id: int) -> void:
	if _enabled and _active_feed == null:
		_attach_best_feed()


func _on_feed_removed(id: int) -> void:
	if _active_feed and _active_feed.get_id() == id:
		_active_feed = null
		visible = false
		if _enabled:
			_status = "No Camera"
			passthrough_changed.emit(true, _status)


func _attach_best_feed() -> bool:
	var feeds := CameraServer.feeds()
	if feeds.is_empty():
		return false

	# Score available feeds: prefer Ultra Wide / Wide Angle on iPhone Pro (widest natural FOV),
	# avoiding Telephoto zoom lenses, falling back to first webcam on desktop.
	var chosen_idx := 0
	var best_score := -100
	for i in feeds.size():
		var f: CameraFeed = feeds[i]
		var score := 0
		var lname := f.get_name().to_lower()
		if f.get_position() == CameraFeed.FEED_BACK:
			score += 50
		if "telephoto" in lname:
			score -= 40
		elif "ultra" in lname:
			score += 25
		elif "wide" in lname or "back camera" in lname:
			score += 20
		if score > best_score:
			best_score = score
			chosen_idx = i

	if _saved_lens_index >= 0 and _saved_lens_index < feeds.size():
		chosen_idx = _saved_lens_index
	_feed_index = chosen_idx
	_activate_feed(feeds[_feed_index])
	return true


func _activate_feed(chosen: CameraFeed) -> void:
	_stop_feed()
	_active_feed = chosen
	_frames_received = 0
	_wait_timer = 0.0
	_retried_session = false
	_bound_datatype = -1
	if not _active_feed.frame_changed.is_connected(_on_frame_changed):
		_active_feed.frame_changed.connect(_on_frame_changed)
	_active_feed.set_active(true)
	# Stay hidden until real camera frames arrive (prevents pink/purple uninitialized YCbCr flash
	# right after the first-launch iOS permission popup).
	visible = false
	_status = "Starting..."
	passthrough_changed.emit(true, _status)


func _on_frame_changed() -> void:
	_frames_received += 1
	if _frames_received == 2 and _active_feed != null:
		var dt := _active_feed.get_datatype()
		if dt != CameraFeed.FEED_NOIMAGE:
			_bind_textures(dt)


func _bind_textures(dt: int) -> void:
	_bound_datatype = dt
	_aspect_synced = false
	_fit_quad_to_frustum()
	var feed_id := _active_feed.get_id()
	var is_ycbcr := (dt == CameraFeed.FEED_YCBCR_SEP or dt == CameraFeed.FEED_YCBCR)

	_tex_y = CameraTexture.new()
	_tex_y.camera_feed_id = feed_id
	_tex_y.which_feed = CameraServer.FEED_Y_IMAGE if is_ycbcr else CameraServer.FEED_RGBA_IMAGE

	if is_ycbcr:
		_tex_cbcr = CameraTexture.new()
		_tex_cbcr.camera_feed_id = feed_id
		_tex_cbcr.which_feed = CameraServer.FEED_CBCR_IMAGE
	else:
		_tex_cbcr = null

	var mat := material_override as ShaderMaterial
	if mat:
		mat.set_shader_parameter("tex_y", _tex_y)
		if _tex_cbcr:
			mat.set_shader_parameter("tex_cbcr", _tex_cbcr)
		mat.set_shader_parameter("is_ycbcr", is_ycbcr)
		var is_back := _active_feed.get_position() == CameraFeed.FEED_BACK
		var xform: Transform2D = _active_feed.feed_transform
		var is_ios_rotated := (OS.get_name() == "iOS") or (absf(xform.x.y) > absf(xform.x.x))
		mat.set_shader_parameter("feed_x", xform.x)
		mat.set_shader_parameter("feed_y", xform.y)
		mat.set_shader_parameter("feed_origin", xform.origin)
		# On iOS, BOTH back and front cameras need Y flipped relative to SCREEN_UV so neither is upside down.
		# Back camera flips X to match natural left-to-right; iOS front camera keeps natural selfie mirror.
		mat.set_shader_parameter("mirror_x", is_back or not is_ios_rotated)
		mat.set_shader_parameter("mirror_y", is_ios_rotated)
		mat.set_shader_parameter("uv_scale", Vector2(1.0, 1.0))

	visible = true
	_status = "Live Camera"
	_debug_info = "%s (%d/%d) • pos=%d • x=(%.1f,%.1f)" % [
		_active_feed.get_name(), _feed_index + 1, CameraServer.feeds().size(),
		_active_feed.get_position(),
		_active_feed.feed_transform.x.x, _active_feed.feed_transform.x.y
	]
	passthrough_changed.emit(true, _status)


func _sync_uv_scale(tex_size: Vector2) -> void:
	_aspect_synced = true
	var vp := get_viewport().get_visible_rect().size
	if vp.x <= 0.0 or vp.y <= 0.0:
		return
	var is_back := _active_feed.get_position() == CameraFeed.FEED_BACK
	var xform: Transform2D = _active_feed.feed_transform
	var rotated := absf(xform.x.y) > absf(xform.x.x)
	var eff_w := tex_size.y if rotated else tex_size.x
	var eff_h := tex_size.x if rotated else tex_size.y
	# On iOS portrait rear cameras, the physical frame is portrait (min/max); guard against
	# a late feed_transform causing a 0.25x landscape-into-portrait over-crop (4x digital zoom).
	if is_back and vp.y > vp.x and eff_w > eff_h:
		var tmp := eff_w
		eff_w = eff_h
		eff_h = tmp
	var cam_aspect := eff_w / eff_h
	var scr_aspect := vp.x / vp.y
	var scale_uv := Vector2(1.0, 1.0)
	if cam_aspect > scr_aspect:
		scale_uv.x = scr_aspect / cam_aspect
	else:
		scale_uv.y = cam_aspect / scr_aspect
	# Never over-zoom a portrait mobile rear camera.
	if is_back:
		scale_uv.x = clampf(scale_uv.x, 0.72, 1.0)
		scale_uv.y = clampf(scale_uv.y, 0.72, 1.0)
	var mat := material_override as ShaderMaterial
	if mat:
		mat.set_shader_parameter("uv_scale", scale_uv)
	print("[CameraPassthrough] feed=", _active_feed.get_name(), " tex=", tex_size, " rot=", rotated, " xform=", xform, " uv_scale=", scale_uv)


func _stop_feed() -> void:
	if _active_feed:
		if _active_feed.frame_changed.is_connected(_on_frame_changed):
			_active_feed.frame_changed.disconnect(_on_frame_changed)
		_active_feed.set_active(false)
		_active_feed = null
	_tex_y = null
	_tex_cbcr = null
	_bound_datatype = -1
	_frames_received = 0
	_wait_timer = 0.0
	_retried_session = false
	_aspect_synced = false

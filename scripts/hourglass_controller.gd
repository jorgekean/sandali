## Full-screen "Phone-as-Hourglass" controller.
##
## * Builds the edge-to-edge superellipse glass vessel and 3D angle-of-repose sand piles.
## * Reads smoothed Input.get_gravity() (with desktop mouse-drag & arrow-key tilt fallback).
## * Tilts the sand pile slopes, bends the multi-layered GPUParticles3D falling stream
##   toward the lower glass wall, and shifts micro-specular sparkle in real time.
## * Smoothly inverts flow direction when the phone is turned upside down WITHOUT
##   resetting elapsed progress — remaining sand in the new upper chamber immediately
##   drains through the center neck.
## * Modulates procedural sand-trickle audio and triggers handheld micro-haptics.
extends Node3D

signal timer_finished
signal flipped(top_is_draining: bool)
signal state_changed

const HourglassGeometry := preload("res://scripts/hourglass_geometry.gd")
const SandThemes := preload("res://scripts/sand_themes.gd")
const StateStore := preload("res://scripts/state_store.gd")

const FLOW_START_ALIGN := 0.22
const FLOW_FULL_ALIGN := 0.88
const EMPTY_EPSILON := 0.0005
const REPOSE_ANGLE_DEG := 33.0
const INVERT_HYSTERESIS := 0.18

@export_group("Timer")
@export_range(5.0, 3600.0, 1.0, "suffix:s") var duration_seconds: float = 60.0
@export_range(0.30, 0.85, 0.01) var sand_fill_ratio: float = 0.64

@export_group("Vessel")
@export var half_height: float = 0.89
@export var bulb_radius: float = 0.505
@export var neck_radius: float = 0.092
@export var wall_thickness: float = 0.022
@export var neck_wall_extra: float = 0.048
@export var neck_wall_width: float = 0.10
@export var depth_ratio: float = 0.36

@export_group("Physics & Sensors")
@export var sensor_smoothing: float = 9.0
@export var desktop_tilt_speed: float = 2.4
@export var mouse_tilt_sensitivity: float = 0.0065
@export var stream_gravity: float = 4.6
@export var invert_sensor_x: bool = false

@export_group("Scene Links")
@export var environment_path: NodePath = ^"../WorldEnvironment"
@export var key_light_path: NodePath = ^"../KeyLight"

## Fraction of total sand currently inside the physical top half of the screen (y > 0).
var sand_in_top: float = 1.0
## True when physical top chamber (y > 0) is draining into physical bottom chamber (y < 0).
var top_is_draining: bool = true
var active_theme_index: int = 0
## Background mode when live camera is off: 0=Dark, 1=Grass, 2=Mountain, 3=Beach, 4=Rain/Dim.
var active_bg_mode: int = 0
## When locked, phone movement/tilt/inversion/shake are ignored so the sand drains steadily.
var motion_locked: bool = false
var state_path: String = StateStore.DEFAULT_PATH
var persistence_enabled: bool = true
var _restoring_state: bool = false
var geo: HourglassGeometry

@onready var glass_outer: MeshInstance3D = $GlassOuter
@onready var glass_inner: MeshInstance3D = $GlassInner
@onready var top_sand: MeshInstance3D = $TopSand
@onready var bottom_sand: MeshInstance3D = $BottomSand
@onready var stream_core: GPUParticles3D = $SandStreamCore
@onready var stream_scatter: GPUParticles3D = $SandStreamScatter
@onready var shake_burst: GPUParticles3D = $SandShakeBurst
@onready var mound_collider: GPUParticlesCollisionBox3D = $MoundCollider
@onready var sand_audio: AudioStreamPlayer = $SandAudio

var _world_env: WorldEnvironment
var _key_light: DirectionalLight3D
var _repose_tan: float = tan(deg_to_rad(REPOSE_ANGLE_DEG))

# Smoothed gravity angle & 3D vector in screen plane (angle 0 -> straight down (0, -1, 0))
var _gravity_angle := 0.0
var _gravity_dir := Vector2(0.0, -1.0)
var _gravity_z := 0.0
var _planar_strength := 1.0
var _sensor_active := false

# Desktop virtual tilt state: angle 0 = upright (gravity -Y), PI = upside down (gravity +Y)
var _desktop_angle := 0.0
var _desktop_rest_angle := 0.0
var _desktop_pitch := 0.0
var _desktop_dragging := false
var _flip_tween: Tween

var _flow := 0.0
var _dimple_amount := 0.0
var _finished := false
var _last_mesh_key := Vector4(INF, INF, INF, INF)
var _last_draining_dir := 1.0

# Realistic granular physics: avalanche slope lag, flip tumble fall, and shake/gyro slosh
var _sand_slope := 0.0
var _sand_z_slope := 0.0
var _tumble_progress := 1.0
var _tumble_landed := true
var _shake_slosh := 0.0
var _shake_vel := 0.0
var _shake_energy := 0.0
var _shake_haptic_cd := 0.0
var _shake_phase := 0.0
var _last_drag_dx := 0.0


func _ready() -> void:
	# Adapt vessel height to fill taller iPhone screens (e.g. 9:19.5) edge-to-edge.
	var vp := get_viewport().get_visible_rect().size
	if vp.x > 0.0 and vp.y > vp.x:
		half_height = maxf(half_height, 0.505 * (vp.y / vp.x))
	geo = HourglassGeometry.new(
			half_height, bulb_radius, neck_radius,
			wall_thickness, neck_wall_extra, neck_wall_width, depth_ratio
	)
	glass_outer.mesh = geo.build_glass_mesh(false)
	glass_inner.mesh = geo.build_glass_mesh(true)
	for bg_path in [^"../CameraBackdrop", ^"../ScenicBackdrop"]:
		var bg := get_node_or_null(bg_path) as MeshInstance3D
		if bg and bg.material_override is ShaderMaterial:
			(bg.material_override as ShaderMaterial).set_shader_parameter("vessel_half_height", half_height)
	_world_env = get_node_or_null(environment_path) as WorldEnvironment
	_key_light = get_node_or_null(key_light_path) as DirectionalLight3D
	if DisplayServer.get_name() == "headless":
		persistence_enabled = false
	if persistence_enabled and restore_saved_state():
		pass
	else:
		apply_theme(active_theme_index)
		set_background_mode(active_bg_mode)
		reset_timer()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST:
		save_state_now()


func _exit_tree() -> void:
	save_state_now()


func save_state_now() -> void:
	if not persistence_enabled or _restoring_state:
		return
	StateStore.save_state({
		"duration_seconds": duration_seconds,
		"active_theme_index": active_theme_index,
		"active_bg_mode": active_bg_mode,
		"motion_locked": motion_locked,
		"sand_in_top": sand_in_top,
		"top_is_draining": top_is_draining,
	}, state_path)


func restore_saved_state() -> bool:
	var data := StateStore.load_state(state_path)
	if data.is_empty():
		return false
	_restoring_state = true
	var is_pro := bool(data.get("pro_unlocked", false))
	duration_seconds = clampf(float(data.get("duration_seconds", duration_seconds)), 5.0, 3600.0)
	# Non-duration customizations require Sandali Pro; free users keep default theme & dark backdrop.
	apply_theme(int(data.get("active_theme_index", 0)) if is_pro else 0)
	set_background_mode(int(data.get("active_bg_mode", 0)) if is_pro else 0)
	top_is_draining = bool(data.get("top_is_draining", true))
	var saved_sand: float = clampf(float(data.get("sand_in_top", 1.0)), 0.0, 1.0)
	var active_rem := saved_sand if top_is_draining else (1.0 - saved_sand)
	# If the previous timer had already finished draining, start fresh & full at the saved duration.
	if active_rem <= EMPTY_EPSILON:
		sand_in_top = 1.0 if top_is_draining else 0.0
	else:
		sand_in_top = saved_sand
	_desktop_rest_angle = 0.0 if top_is_draining else PI
	_desktop_angle = _desktop_rest_angle
	_gravity_angle = _desktop_rest_angle
	_gravity_dir = Vector2(sin(_gravity_angle), -cos(_gravity_angle))
	set_motion_locked(bool(data.get("motion_locked", false)) if is_pro else false)
	_dimple_amount = 0.0
	_tumble_progress = 1.0
	_tumble_landed = true
	_finished = false
	_update_sand_meshes(true)
	_restoring_state = false
	state_changed.emit()
	return true


func _process(delta: float) -> void:
	_update_gravity(delta)
	_update_shake(delta)
	_simulate_flow(delta)
	_update_sand_meshes(false)
	_update_streams_and_audio()
	_update_shader_uniforms()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE, KEY_F:
				flip()
			KEY_R:
				reset_timer()
			KEY_1:
				set_duration(60.0)
			KEY_2:
				set_duration(180.0)
			KEY_3:
				set_duration(300.0)
			KEY_4:
				set_duration(900.0)
			KEY_5:
				set_duration(1800.0)
			KEY_T:
				apply_theme(active_theme_index + 1)
			KEY_S:
				apply_shake_impulse(Vector2(randf_range(-1.0, 1.0), 0.7).normalized() * 6.5)
	elif event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			_desktop_dragging = event.pressed
			if not event.pressed:
				_last_drag_dx = 0.0
	elif event is InputEventMouseMotion and _desktop_dragging \
			and event.device != InputEvent.DEVICE_ID_EMULATION:
		_desktop_angle = clampf(_desktop_angle + event.relative.x * mouse_tilt_sensitivity,
				_desktop_rest_angle - 1.35, _desktop_rest_angle + 1.35)
		# Rapid mouse wiggle / direction reversals while dragging simulate shaking.
		var speed: float = event.relative.length()
		if speed > 22.0 or (absf(event.relative.x) > 10.0 and signf(event.relative.x) != signf(_last_drag_dx) and absf(_last_drag_dx) > 10.0):
			apply_shake_impulse(Vector2(event.relative.x, -event.relative.y) * 0.16)
		_last_drag_dx = event.relative.x


# --- Public API (also called by HUD) -----------------------------------------

func reset_timer() -> void:
	sand_in_top = 1.0 if top_is_draining else 0.0
	_dimple_amount = 0.0
	_tumble_progress = 1.0
	_tumble_landed = true
	_finished = false
	_update_sand_meshes(true)
	save_state_now()
	state_changed.emit()


func set_duration(seconds: float) -> void:
	duration_seconds = maxf(5.0, seconds)
	reset_timer()


func remaining_seconds() -> float:
	var active_sand := sand_in_top if top_is_draining else (1.0 - sand_in_top)
	return active_sand * duration_seconds


func active_flow() -> float:
	return _flow


func is_sensor_active() -> bool:
	return _sensor_active


func shake_energy() -> float:
	return _shake_energy


func is_motion_locked() -> bool:
	return motion_locked


func set_motion_locked(locked: bool) -> void:
	if motion_locked == locked:
		return
	motion_locked = locked
	if motion_locked:
		_shake_vel = 0.0
		_shake_energy = 0.0
		_desktop_rest_angle = 0.0 if top_is_draining else PI
		_desktop_angle = _desktop_rest_angle
	save_state_now()
	state_changed.emit()


func set_background_mode(mode: int) -> void:
	active_bg_mode = clampi(mode, 0, 4)
	var scenic := get_node_or_null(^"../ScenicBackdrop") as MeshInstance3D
	if scenic:
		scenic.visible = (active_bg_mode > 0)
		var mat := scenic.material_override as ShaderMaterial
		if mat and active_bg_mode > 0:
			mat.set_shader_parameter("bg_mode", active_bg_mode)
	save_state_now()
	state_changed.emit()


## Inject a shake impulse (m/s^2 equivalent in screen XY) from sensors or desktop input.
func apply_shake_impulse(impulse: Vector2) -> void:
	if motion_locked:
		return
	var mag := impulse.length()
	if mag < 0.8:
		return
	var dir_x := clampf(impulse.x, -14.0, 14.0)
	_shake_vel = clampf(_shake_vel + dir_x * 0.95, -9.0, 9.0)
	_shake_energy = clampf(_shake_energy + mag * 0.085, 0.0, 1.0)
	if _shake_energy > 0.32 and _shake_haptic_cd <= 0.0:
		_shake_haptic_cd = 0.18
		if DisplayServer.get_name() != "headless":
			Input.vibrate_handheld(22, clampf(_shake_energy * 0.45, 0.15, 0.5))


## Smoothly flips the hourglass without resetting elapsed progress.
## On mobile (or when motion-locked), swaps the chamber contents in place and triggers
## the smooth gravity tumble so you can flip without physically turning the phone over.
## On desktop without sensors, smoothly rotates the virtual gravity 180 degrees.
func flip() -> void:
	if _sensor_active or motion_locked:
		sand_in_top = 1.0 - sand_in_top
		_finished = false
		_dimple_amount = 0.0
		_tumble_progress = 0.0
		_tumble_landed = false
		_shake_energy = maxf(_shake_energy, 0.28)
		_trigger_flip_haptic()
		flipped.emit(top_is_draining)
		state_changed.emit()
		return

	_desktop_rest_angle = 0.0 if absf(wrapf(_desktop_rest_angle, -PI, PI)) > PI * 0.5 else PI
	if _flip_tween:
		_flip_tween.kill()
	_flip_tween = create_tween()
	_flip_tween.tween_property(self, "_desktop_angle", _desktop_rest_angle, 0.55) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	_trigger_flip_haptic()


func apply_theme(index: int) -> void:
	active_theme_index = posmod(index, SandThemes.count())
	var theme := SandThemes.get_theme(active_theme_index)

	var sand_mat := top_sand.material_override as ShaderMaterial
	if sand_mat:
		sand_mat.set_shader_parameter("color_amber", theme["color_amber"])
		sand_mat.set_shader_parameter("color_quartz", theme["color_quartz"])
		sand_mat.set_shader_parameter("color_ochre", theme["color_ochre"])
		sand_mat.set_shader_parameter("scatter_tint", theme["scatter_tint"])
		sand_mat.set_shader_parameter("sparkle_color", theme["sparkle_color"])
		sand_mat.set_shader_parameter("sparkle_intensity", theme["sparkle_intensity"])

	for g in [glass_outer, glass_inner]:
		var gmat := g.material_override as ShaderMaterial
		if gmat:
			gmat.set_shader_parameter("glass_tint", theme["glass_tint"])
			gmat.set_shader_parameter("edge_tint", theme["edge_tint"])

	for p in [stream_core, stream_scatter, shake_burst]:
		if p and p.draw_pass_1 is PrimitiveMesh:
			var smat := (p.draw_pass_1 as PrimitiveMesh).material as StandardMaterial3D
			if smat:
				smat.albedo_color = theme["stream_color"]

	if _world_env and _world_env.environment and _world_env.environment.sky:
		var sky_mat := _world_env.environment.sky.sky_material as ProceduralSkyMaterial
		if sky_mat:
			sky_mat.sky_top_color = theme["bg_top"]
			sky_mat.sky_horizon_color = theme["bg_horizon"]
			sky_mat.ground_bottom_color = theme["bg_top"]
			sky_mat.ground_horizon_color = theme["bg_horizon"]

	save_state_now()
	state_changed.emit()


# --- Gravity, Tilt & Inversion -----------------------------------------------

func _update_gravity(delta: float) -> void:
	if motion_locked:
		var steady_angle := 0.0 if top_is_draining else PI
		var w_lock := 1.0 - exp(-10.0 * delta)
		_gravity_angle = lerp_angle(_gravity_angle, steady_angle, w_lock)
		_gravity_dir = Vector2(sin(_gravity_angle), -cos(_gravity_angle))
		_gravity_z = lerpf(_gravity_z, 0.0, w_lock)
		_planar_strength = lerpf(_planar_strength, 1.0, w_lock)
		_tumble_progress = minf(1.0, _tumble_progress + delta / 0.45)
		return

	var target := _read_gravity_vector(delta)
	var target_angle := atan2(target.x, -target.y)
	var w := 1.0 - exp(-sensor_smoothing * delta)
	_gravity_angle = lerp_angle(_gravity_angle, target_angle, w)
	_gravity_dir = Vector2(sin(_gravity_angle), -cos(_gravity_angle))

	# Detect physical inversion (phone turned upside down) with hysteresis so
	# holding nearly horizontal doesn't flicker.
	var prev_draining := top_is_draining
	if top_is_draining and _gravity_dir.y > INVERT_HYSTERESIS:
		top_is_draining = false
	elif not top_is_draining and _gravity_dir.y < -INVERT_HYSTERESIS:
		top_is_draining = true

	if top_is_draining != prev_draining:
		_finished = false
		_dimple_amount = 0.0
		# Start smooth gravity-driven sand tumble from cap -> neck instead of instant teleport!
		_tumble_progress = 0.0
		_tumble_landed = false
		# Invert carried avalanche slope smoothly into the new chamber frame.
		_sand_slope = clampf(-_sand_slope * 0.65, -0.9, 0.9)
		_trigger_flip_haptic()
		flipped.emit(top_is_draining)
		state_changed.emit()

	# Advance flip tumble fall (accelerating under gravity over ~0.46s) with soft landing settle.
	if _tumble_progress < 1.0:
		var tumble_rate := 1.0 / 0.46
		# Slow tumble if phone is held nearly flat on a table.
		tumble_rate *= clampf(_planar_strength, 0.25, 1.0)
		_tumble_progress = minf(1.0, _tumble_progress + delta * tumble_rate)
		if _tumble_progress >= 0.80 and not _tumble_landed:
			_tumble_landed = true
			_shake_energy = maxf(_shake_energy, 0.34)
			_shake_vel += _gravity_dir.x * 2.2
			if DisplayServer.get_name() != "headless":
				Input.vibrate_handheld(18, 0.24)


func _read_gravity_vector(delta: float) -> Vector2:
	var g := Input.get_gravity()
	if g.length_squared() < 0.25:
		g = Input.get_accelerometer()
	if g.length_squared() > 0.25:
		_sensor_active = true
		if invert_sensor_x:
			g.x = -g.x
		var gn := g.normalized()
		var w_z := 1.0 - exp(-8.0 * delta)
		_gravity_z = lerpf(_gravity_z, gn.z, w_z)
		var planar := Vector2(gn.x, gn.y)
		var p_len := planar.length()
		_planar_strength = lerpf(_planar_strength, p_len, w_z)
		# Keep the last in-plane direction when lying nearly flat on a desk.
		if p_len > 0.22:
			return planar / p_len
		return _gravity_dir

	# Desktop fallback: Arrow keys / A-D tilt left-right; Up/Down pitch forward/back (lay flat).
	_sensor_active = false
	var axis := Input.get_axis("ui_left", "ui_right")
	if is_zero_approx(axis):
		axis = float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A))
	if not is_zero_approx(axis):
		_desktop_angle += axis * desktop_tilt_speed * delta
		if absf(wrapf(_desktop_angle - _desktop_rest_angle, -PI, PI)) > PI * 0.62:
			_desktop_rest_angle = 0.0 if absf(wrapf(_desktop_rest_angle, -PI, PI)) > PI * 0.5 else PI
	elif not _desktop_dragging and (_flip_tween == null or not _flip_tween.is_running()):
		_desktop_angle = lerp_angle(_desktop_angle, _desktop_rest_angle, 1.0 - exp(-5.0 * delta))

	var pitch_axis := Input.get_axis("ui_down", "ui_up")
	if not is_zero_approx(pitch_axis):
		_desktop_pitch = clampf(_desktop_pitch + pitch_axis * 1.8 * delta, -1.35, 1.35)
	else:
		_desktop_pitch = lerpf(_desktop_pitch, 0.0, 1.0 - exp(-4.5 * delta))
	_gravity_z = sin(_desktop_pitch)
	_planar_strength = cos(_desktop_pitch)

	return Vector2(sin(_desktop_angle), -cos(_desktop_angle))


func _trigger_flip_haptic() -> void:
	if DisplayServer.get_name() != "headless":
		Input.vibrate_handheld(35, 0.38)


func _update_shake(delta: float) -> void:
	_shake_haptic_cd = maxf(0.0, _shake_haptic_cd - delta)

	if not motion_locked:
		# Mobile linear acceleration: raw accelerometer minus smooth gravity vector.
		var accel := Input.get_accelerometer()
		var grav := Input.get_gravity()
		if accel.length_squared() > 0.25 and grav.length_squared() > 0.25:
			var lin := accel - grav
			if invert_sensor_x:
				lin.x = -lin.x
			var lin_xy := Vector2(lin.x, lin.y)
			if lin_xy.length() > 2.2:
				apply_shake_impulse(lin_xy * delta * 18.0)

		# Gyroscope rotational inertia (twisting/whipping phone imparts subtle sand slosh).
		var gyro := Input.get_gyroscope()
		if absf(gyro.z) > 0.65:
			_shake_vel = clampf(_shake_vel - gyro.z * delta * 3.8, -8.5, 8.5)
			_shake_energy = clampf(_shake_energy + absf(gyro.z) * delta * 0.14, 0.0, 1.0)

		# Desktop continuous shake while holding S key.
		if Input.is_key_pressed(KEY_S):
			_shake_phase += delta * 26.0
			apply_shake_impulse(Vector2(sin(_shake_phase) * 8.5, cos(_shake_phase * 1.3) * 4.5) * delta * 14.0)

	# Damped spring oscillator for realistic granular sloshing.
	var spring_acc := -74.0 * _shake_slosh - 7.8 * _shake_vel
	_shake_vel += spring_acc * delta
	_shake_slosh = clampf(_shake_slosh + _shake_vel * delta, -0.75, 0.75)
	_shake_energy = maxf(0.0, _shake_energy - 1.35 * delta)


# --- Flow Simulation ---------------------------------------------------------

func _simulate_flow(delta: float) -> void:
	var draining_amount := sand_in_top if top_is_draining else (1.0 - sand_in_top)
	# Only pause when nearly dead-flat (~0-5 deg off horizontal); even a slight lift resumes flow.
	var align := (-_gravity_dir.y if top_is_draining else _gravity_dir.y) * smoothstep(0.08, 0.22, _planar_strength)
	# Wait for tumbling sand to reach the neck after a flip before pouring through.
	var settle_gate := smoothstep(0.58, 0.90, _tumble_progress)
	_flow = smoothstep(FLOW_START_ALIGN, FLOW_FULL_ALIGN, align) * settle_gate if draining_amount > EMPTY_EPSILON else 0.0

	var transfer := _flow * delta / duration_seconds
	if top_is_draining:
		sand_in_top = maxf(0.0, sand_in_top - transfer)
	else:
		sand_in_top = minf(1.0, sand_in_top + transfer)

	# Smooth granular avalanche lag: sand cascades toward gravity instead of snapping rigidly.
	var world_sign := 1.0 if top_is_draining else -1.0
	var gy_abs := maxf(absf(_gravity_dir.y), 0.36)
	var target_slope := clampf(_gravity_dir.x / gy_abs, -1.15, 1.15) * world_sign
	var cascade_speed := lerpf(5.8, 10.5, _shake_energy)
	_sand_slope = lerpf(_sand_slope, target_slope, 1.0 - exp(-cascade_speed * delta))
	var target_z_slope := clampf(_gravity_z * 0.55, -0.55, 0.55) * world_sign
	_sand_z_slope = lerpf(_sand_z_slope, target_z_slope, 1.0 - exp(-6.0 * delta))

	# Vortex dimple deepens smoothly while actively draining.
	var target_dimple := 0.22 * _flow * smoothstep(0.0, 0.14, draining_amount)
	_dimple_amount = lerpf(_dimple_amount, target_dimple, 1.0 - exp(-3.5 * delta))

	var remaining := sand_in_top if top_is_draining else (1.0 - sand_in_top)
	if remaining <= EMPTY_EPSILON and not _finished:
		_finished = true
		if DisplayServer.get_name() != "headless":
			Input.vibrate_handheld(220, 0.72)
		timer_finished.emit()
		state_changed.emit()
	elif remaining > EMPTY_EPSILON:
		_finished = false


# --- Dynamic 3D Sand Meshes --------------------------------------------------

func _update_sand_meshes(force: bool) -> void:
	var total_area := sand_fill_ratio * geo.chamber_area()
	var draining_amt := sand_in_top if top_is_draining else (1.0 - sand_in_top)
	var receiving_amt := 1.0 - draining_amt
	var world_sign := 1.0 if top_is_draining else -1.0

	# Free-surface slope tracks the tilted gravity vector (normal to gravity).
	# In gravity frame (+Y = -gravity_dir.y * world_sign):
	# When gravity tilts toward +X, sand slides toward +X, so surface slopes DOWN toward +X:
	# dy_grav / dx = gravity_dir.x / max(|gravity_dir.y|, 0.38) * (-1) ->Wait:
	# If gravity = (+0.5, -0.866), down is right-down, so right side is LOWER: slope < 0?
	# Wait: sand pools on the right (+X) side, so the free surface is HORIZONTAL in real world:
	# real-world up = (-gx, -gy). A horizontal surface has normal = (-gx, -gy), so
	# (-gx) * dx + (-gy) * dy = 0  =>  dy / dx = -gx / gy.
	# For gx = +0.5, gy = -0.866: dy/dx = +0.577 (higher on the right? Wait: gravity pulls right,
	# so the liquid/sand level is perpendicular to gravity: right side of phone is LOWER in real world,
	# meaning in phone coords it rises higher on the +X side to stay level! YES: dy/dx = -gx / gy = +0.577!)
	var slope := clampf(_sand_slope + _shake_slosh * world_sign, -1.25, 1.25)
	# Gravity-accelerated fall curve during a flip tumble (1.0 -> 0.0 as sand slides to its new floor).
	var fall_offset := pow(1.0 - _tumble_progress, 2.0)
	# Shaking or tumbling temporarily levels out the granular angle of repose & softens the vortex dimple.
	var agitation := clampf(maxf(_shake_energy, fall_offset * 0.85), 0.0, 1.0)
	var effective_repose := lerpf(_repose_tan, tan(deg_to_rad(13.0)), agitation * 0.85)
	var effective_dimple := _dimple_amount * (1.0 - agitation * 0.65)
	# Stream bends toward +gravity_dir.x; shift receiving mound apex toward impact point.
	var peak_x := clampf(_gravity_dir.x * 0.24 - _shake_slosh * 0.14, -0.28, 0.28)

	var dir_tag := world_sign
	var key := Vector4(draining_amt, slope, effective_repose + fall_offset * 2.0, peak_x + _sand_z_slope)
	if not force and dir_tag == _last_draining_dir and key.distance_to(_last_mesh_key) < 0.0012:
		return
	_last_mesh_key = key
	_last_draining_dir = dir_tag

	var drain_mesh: ArrayMesh = null
	if draining_amt > EMPTY_EPSILON:
		var level := geo.solve_draining(draining_amt * total_area, effective_dimple, slope, effective_repose)
		drain_mesh = geo.build_sand_pile(true, world_sign, level, effective_dimple, slope, effective_repose, _sand_z_slope, fall_offset)

	var recv_mesh: ArrayMesh = null
	var apex_y_world := -half_height * world_sign
	if receiving_amt > EMPTY_EPSILON:
		var peak := geo.solve_receiving(receiving_amt * total_area, peak_x, slope, effective_repose)
		recv_mesh = geo.build_sand_pile(false, world_sign, peak, peak_x, slope, effective_repose, _sand_z_slope, fall_offset)
		apex_y_world = geo.receiving_apex_y(peak, peak_x, slope, effective_repose) * world_sign

	if top_is_draining:
		top_sand.mesh = drain_mesh
		bottom_sand.mesh = recv_mesh
	else:
		top_sand.mesh = recv_mesh
		bottom_sand.mesh = drain_mesh

	# Position collision box & shake grain emitter strictly inside the inner glass cavity.
	var collider_offset := -0.05 * world_sign
	mound_collider.position = Vector3(peak_x, apex_y_world + collider_offset, 0.0)
	if shake_burst:
		var safe_r := maxf(geo.inner_radius(apex_y_world) - 0.08, 0.04)
		var burst_x := clampf(peak_x * 0.45, -safe_r * 0.4, safe_r * 0.4)
		shake_burst.position = Vector3(burst_x, apex_y_world + 0.02 * world_sign, 0.0)
		var spm := shake_burst.process_material as ParticleProcessMaterial
		if spm:
			spm.emission_box_extents = Vector3(minf(safe_r * 0.55, 0.24), 0.02, 0.045)


# --- Multi-Layered Particles & Audio -----------------------------------------

func _update_streams_and_audio() -> void:
	var emitting := _flow > 0.02
	var grav_vec := Vector3(_gravity_dir.x + _shake_slosh * 0.65, _gravity_dir.y, 0.0) * stream_gravity
	var init_dir := Vector3(_gravity_dir.x, _gravity_dir.y, 0.0).normalized()

	for p in [stream_core, stream_scatter]:
		if p.emitting != emitting:
			p.emitting = emitting
		p.amount_ratio = clampf(_flow, 0.08, 1.0)
		var ppm := p.process_material as ParticleProcessMaterial
		if ppm:
			ppm.gravity = grav_vec
			ppm.direction = init_dir

	if shake_burst:
		var recv_amt := (1.0 - sand_in_top) if top_is_draining else sand_in_top
		var burst_on := _shake_energy > 0.12 and recv_amt > 0.02
		if shake_burst.emitting != burst_on:
			shake_burst.emitting = burst_on
		shake_burst.amount_ratio = clampf(_shake_energy, 0.1, 1.0)
		var spm := shake_burst.process_material as ParticleProcessMaterial
		if spm:
			spm.gravity = grav_vec
			spm.direction = Vector3(_shake_slosh * 0.8, 1.0 if top_is_draining else -1.0, 0.0).normalized()

	if sand_audio:
		sand_audio.set("target_flow", _flow)
		sand_audio.set("target_shake", _shake_energy)


func _update_shader_uniforms() -> void:
	var tilt_vec := Vector2(_gravity_dir.x, _gravity_dir.y + 1.0)
	var sand_mat := top_sand.material_override as ShaderMaterial
	if sand_mat:
		sand_mat.set_shader_parameter("tilt_offset", tilt_vec)
		if _key_light:
			sand_mat.set_shader_parameter("light_dir_world", _key_light.global_transform.basis.z.normalized())

	for g in [glass_outer, glass_inner]:
		var gmat := g.material_override as ShaderMaterial
		if gmat:
			gmat.set_shader_parameter("tilt_offset", tilt_vec)

	# Keep fixed scenic backgrounds upright in the real world when the phone is physically inverted.
	var scenic := get_node_or_null(^"../ScenicBackdrop") as MeshInstance3D
	if scenic and scenic.visible and scenic.material_override is ShaderMaterial:
		(scenic.material_override as ShaderMaterial).set_shader_parameter("flip_180", not top_is_draining)

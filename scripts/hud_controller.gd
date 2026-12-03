## Tap-to-toggle frosted glassmorphic HUD.
##
## * Completely hidden on launch so 100% of the screen is pure glass and sand.
## * A short tap/click anywhere smoothly fades & slides in the glassmorphic cards.
## * Auto-hides after 4 seconds of inactivity or when tapping the background again.
extends CanvasLayer

const SandThemes := preload("res://scripts/sand_themes.gd")

const PRESETS := [
	{"label": "1m", "seconds": 60.0},
	{"label": "3m", "seconds": 180.0},
	{"label": "5m", "seconds": 300.0},
	{"label": "15m", "seconds": 900.0},
	{"label": "30m", "seconds": 1800.0},
]
const BG_OPTIONS := [
	{"label": "Dark", "mode": 0},
	{"label": "Grass", "mode": 1},
	{"label": "Mountain", "mode": 2},
	{"label": "Beach", "mode": 3},
	{"label": "Rain", "mode": 4},
]
const AUTO_HIDE_SECONDS := 4.0
const TAP_MAX_MOVE_PX := 18.0
const TAP_MAX_TIME_SEC := 0.38

@export var hourglass_path: NodePath = ^"../Hourglass"
@export var camera_backdrop_path: NodePath = ^"../CameraBackdrop"
@export var iap_manager_path: NodePath = ^"../IAPManager"

@onready var root_control: Control = $Root
@onready var top_card: PanelContainer = $Root/TopCard
@onready var top_backdrop: ColorRect = $Root/TopCard/Backdrop
@onready var time_label: Label = $Root/TopCard/Margin/VBox/TimeLabel
@onready var subtitle_label: Label = $Root/TopCard/Margin/VBox/SubtitleLabel
@onready var lock_card: PanelContainer = $Root/LockCard
@onready var lock_backdrop: ColorRect = $Root/LockCard/Backdrop
@onready var lock_button: Button = $Root/LockCard/LockButton

@onready var bottom_card: PanelContainer = $Root/BottomCard
@onready var bottom_backdrop: ColorRect = $Root/BottomCard/Backdrop
@onready var preset_row: HBoxContainer = $Root/BottomCard/Margin/VBox/PresetRow
@onready var custom_row: HBoxContainer = $Root/BottomCard/Margin/VBox/CustomRow
@onready var custom_value_label: Label = $Root/BottomCard/Margin/VBox/CustomRow/CustomValue
@onready var theme_row: HBoxContainer = $Root/BottomCard/Margin/VBox/ThemeRow
@onready var theme_name_label: Label = $Root/BottomCard/Margin/VBox/ThemeHeader/ThemeName
@onready var bg_row: HBoxContainer = $Root/BottomCard/Margin/VBox/BgRow
@onready var bg_button: Button = $Root/BottomCard/Margin/VBox/ActionRow/BgButton
@onready var flip_button: Button = $Root/BottomCard/Margin/VBox/ActionRow/FlipButton
@onready var reset_button: Button = $Root/BottomCard/Margin/VBox/ActionRow/ResetButton
@onready var camera_button: Button = $Root/BottomCard/Margin/VBox/ActionRow/CameraButton
@onready var lens_button: Button = $Root/BottomCard/Margin/VBox/ActionRow/LensButton

@onready var paywall_overlay: ColorRect = $PaywallOverlay
@onready var paywall_card: PanelContainer = $PaywallOverlay/PaywallCard
@onready var paywall_backdrop: ColorRect = $PaywallOverlay/PaywallCard/Backdrop
@onready var paywall_status: Label = $PaywallOverlay/PaywallCard/Margin/VBox/StatusLabel
@onready var buy_button: Button = $PaywallOverlay/PaywallCard/Margin/VBox/BuyButton
@onready var restore_button: Button = $PaywallOverlay/PaywallCard/Margin/VBox/SecondaryRow/RestoreButton
@onready var close_paywall_button: Button = $PaywallOverlay/PaywallCard/Margin/VBox/SecondaryRow/CloseButton

var _hg: Node3D
var _cam_backdrop: MeshInstance3D
var _iap: Node
var _hud_visible := false
var _paywall_visible := false
var _inactivity := 0.0
var _anim_tween: Tween
var _top_rest_y := 0.0
var _lock_rest_y := 0.0
var _bottom_rest_y := 0.0
var _custom_seconds := 120.0

var _preset_buttons: Array[Button] = []
var _custom_toggle_btn: Button
var _theme_buttons: Array[Button] = []
var _bg_buttons: Array[Button] = []

# Tap-vs-drag detection
var _press_pos := Vector2.ZERO
var _press_time := 0.0
var _tracking_tap := false


func _ready() -> void:
	_hg = get_node_or_null(hourglass_path) as Node3D
	_cam_backdrop = get_node_or_null(camera_backdrop_path) as MeshInstance3D
	_iap = get_node_or_null(iap_manager_path)
	_build_presets()
	_build_themes()
	_build_backgrounds()
	_wire_actions()

	# Hide completely on launch (100% pure glass & sand).
	root_control.visible = false
	root_control.modulate.a = 0.0
	paywall_overlay.visible = false
	custom_row.visible = false
	bg_row.visible = false

	top_card.resized.connect(_sync_backdrop_sizes)
	lock_card.resized.connect(_sync_backdrop_sizes)
	bottom_card.resized.connect(_sync_backdrop_sizes)
	paywall_card.resized.connect(_sync_backdrop_sizes)
	call_deferred("_capture_rest_positions")

	if _hg:
		_hg.connect("state_changed", _refresh_ui)
	if _cam_backdrop:
		_cam_backdrop.connect("passthrough_changed", func(_e: bool, _s: String) -> void: _refresh_ui())
	if _iap:
		_iap.connect("entitlement_changed", _on_entitlement_changed)
		_iap.connect("price_updated", func(_p: String) -> void: _refresh_ui())
		_iap.connect("purchase_status", _on_purchase_status)
	_refresh_ui()


func _capture_rest_positions() -> void:
	_top_rest_y = top_card.position.y
	_lock_rest_y = lock_card.position.y
	_bottom_rest_y = bottom_card.position.y
	_sync_backdrop_sizes()


func _sync_backdrop_sizes() -> void:
	for pair in [[top_card, top_backdrop], [lock_card, lock_backdrop], [bottom_card, bottom_backdrop], [paywall_card, paywall_backdrop]]:
		var card: Control = pair[0]
		var rect: ColorRect = pair[1]
		var mat := rect.material as ShaderMaterial
		if mat:
			mat.set_shader_parameter("rect_size_px", card.size)


func _process(delta: float) -> void:
	if not _hud_visible:
		return
	if _hg:
		time_label.text = _format_time(_hg.call("remaining_seconds"))
		if _cam_backdrop and _cam_backdrop.call("is_enabled"):
			var info: String = _cam_backdrop.call("debug_info")
			subtitle_label.text = info if not info.is_empty() else "Starting camera..."
		else:
			var sensor: bool = _hg.call("is_sensor_active")
			subtitle_label.text = "Tilt or shake phone  •  Invert to flip" if sensor \
					else "Drag / ← →: tilt  •  S / wiggle: shake  •  C: camera"

	if _paywall_visible:
		_inactivity = 0.0
		return
	_inactivity += delta
	if _inactivity >= AUTO_HIDE_SECONDS:
		set_hud_visible(false)


func _input(event: InputEvent) -> void:
	if _paywall_visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_H:
			set_hud_visible(not _hud_visible)
			return
		elif event.keycode == KEY_C and _cam_backdrop:
			if _require_pro():
				_cam_backdrop.call("toggle")
			return

	# Detect a clean tap / click (distinguishing it from a tilt drag).
	if event is InputEventScreenTouch:
		_handle_pointer(event.pressed, event.position)
	elif event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION \
			and event.button_index == MOUSE_BUTTON_LEFT:
		_handle_pointer(event.pressed, event.position)


func _handle_pointer(pressed: bool, pos: Vector2) -> void:
	if pressed:
		_tracking_tap = true
		_press_pos = pos
		_press_time = Time.get_ticks_msec() / 1000.0
		if _hud_visible and _point_in_cards(pos):
			_inactivity = 0.0
	elif _tracking_tap:
		_tracking_tap = false
		var elapsed := (Time.get_ticks_msec() / 1000.0) - _press_time
		if elapsed <= TAP_MAX_TIME_SEC and pos.distance_to(_press_pos) <= TAP_MAX_MOVE_PX:
			if not _hud_visible:
				set_hud_visible(true)
			elif not _point_in_cards(pos):
				set_hud_visible(false)
			else:
				_inactivity = 0.0


func _point_in_cards(pos: Vector2) -> bool:
	return top_card.get_global_rect().has_point(pos) \
			or lock_card.get_global_rect().has_point(pos) \
			or bottom_card.get_global_rect().has_point(pos)


func set_hud_visible(show_hud: bool) -> void:
	if _hud_visible == show_hud:
		if show_hud:
			_inactivity = 0.0
		return
	_hud_visible = show_hud
	_inactivity = 0.0
	_sync_backdrop_sizes()

	if _anim_tween:
		_anim_tween.kill()
	_anim_tween = create_tween().set_parallel(true)

	if show_hud:
		root_control.visible = true
		_refresh_ui()
		top_card.position.y = _top_rest_y - 32.0
		lock_card.position.y = _lock_rest_y - 24.0
		bottom_card.position.y = _bottom_rest_y + 42.0
		_anim_tween.tween_property(root_control, "modulate:a", 1.0, 0.26).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_anim_tween.tween_property(top_card, "position:y", _top_rest_y, 0.28).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_anim_tween.tween_property(lock_card, "position:y", _lock_rest_y, 0.29).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_anim_tween.tween_property(bottom_card, "position:y", _bottom_rest_y, 0.30).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	else:
		_anim_tween.tween_property(root_control, "modulate:a", 0.0, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		_anim_tween.tween_property(top_card, "position:y", _top_rest_y - 24.0, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		_anim_tween.tween_property(lock_card, "position:y", _lock_rest_y - 18.0, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		_anim_tween.tween_property(bottom_card, "position:y", _bottom_rest_y + 32.0, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		_anim_tween.chain().tween_callback(func() -> void: root_control.visible = false)


func is_hud_visible() -> bool:
	return _hud_visible


func is_paywall_visible() -> bool:
	return _paywall_visible


func _is_pro() -> bool:
	return _iap == null or bool(_iap.call("is_pro_unlocked"))


## Returns true if Sandali Pro is unlocked; otherwise presents the glassmorphic Paywall.
func _require_pro() -> bool:
	if _is_pro():
		return true
	show_paywall()
	return false


func show_paywall() -> void:
	_paywall_visible = true
	_inactivity = 0.0
	paywall_overlay.visible = true
	paywall_status.text = "Free version includes default Dark theme & all timer durations."
	_refresh_ui()
	call_deferred("_sync_backdrop_sizes")


func hide_paywall() -> void:
	_paywall_visible = false
	_inactivity = 0.0
	paywall_overlay.visible = false


func _on_entitlement_changed(unlocked: bool) -> void:
	if unlocked and _paywall_visible:
		hide_paywall()
	_refresh_ui()


func _on_purchase_status(msg: String, is_err: bool) -> void:
	paywall_status.text = msg
	paywall_status.add_theme_color_override("font_color",
			Color(1.0, 0.65, 0.62, 0.95) if is_err else Color(0.75, 0.95, 0.92, 0.92))


# --- Dynamic Controls Setup --------------------------------------------------

func _build_presets() -> void:
	for child in preset_row.get_children():
		child.queue_free()
	_preset_buttons.clear()

	for p in PRESETS:
		var btn := _make_pill_button(p["label"])
		var secs: float = p["seconds"]
		btn.pressed.connect(func() -> void:
			_inactivity = 0.0
			custom_row.visible = false
			if _hg:
				_hg.call("set_duration", secs)
			_refresh_ui()
		)
		preset_row.add_child(btn)
		_preset_buttons.append(btn)

	_custom_toggle_btn = _make_pill_button("Custom")
	_custom_toggle_btn.pressed.connect(func() -> void:
		_inactivity = 0.0
		custom_row.visible = not custom_row.visible
		if _hg:
			_custom_seconds = float(_hg.get("duration_seconds"))
		_update_custom_label()
		call_deferred("_sync_backdrop_sizes")
	)
	preset_row.add_child(_custom_toggle_btn)


func _build_themes() -> void:
	for child in theme_row.get_children():
		child.queue_free()
	_theme_buttons.clear()

	for i in SandThemes.count():
		var t := SandThemes.get_theme(i)
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(0, 74)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.focus_mode = Control.FOCUS_NONE
		btn.text = ""
		var idx := i
		btn.pressed.connect(func() -> void:
			_inactivity = 0.0
			if idx > 0 and not _require_pro():
				return
			if _hg:
				_hg.call("apply_theme", idx)
			_refresh_ui()
		)
		_style_swatch(btn, t["swatch"], false)
		theme_row.add_child(btn)
		_theme_buttons.append(btn)


func _build_backgrounds() -> void:
	for child in bg_row.get_children():
		child.queue_free()
	_bg_buttons.clear()

	for opt in BG_OPTIONS:
		var btn := _make_pill_button(opt["label"])
		btn.custom_minimum_size = Vector2(0, 68)
		btn.add_theme_font_size_override("font_size", 28)
		var mode: int = opt["mode"]
		btn.pressed.connect(func() -> void:
			_inactivity = 0.0
			if mode > 0 and not _require_pro():
				return
			if _cam_backdrop and _cam_backdrop.call("is_enabled"):
				_cam_backdrop.call("set_enabled", false)
			if _hg:
				_hg.call("set_background_mode", mode)
			_refresh_ui()
		)
		bg_row.add_child(btn)
		_bg_buttons.append(btn)


func _wire_actions() -> void:
	lock_button.pressed.connect(func() -> void:
		_inactivity = 0.0
		if not _require_pro():
			return
		if _hg:
			var cur: bool = _hg.call("is_motion_locked")
			_hg.call("set_motion_locked", not cur)
		_refresh_ui()
	)
	bg_button.pressed.connect(func() -> void:
		_inactivity = 0.0
		if not _require_pro():
			return
		if _cam_backdrop and _cam_backdrop.call("is_enabled"):
			_cam_backdrop.call("set_enabled", false)
			bg_row.visible = true
		else:
			bg_row.visible = not bg_row.visible
		_refresh_ui()
		call_deferred("_sync_backdrop_sizes")
	)
	flip_button.pressed.connect(func() -> void:
		_inactivity = 0.0
		if _hg:
			_hg.call("flip")
	)
	reset_button.pressed.connect(func() -> void:
		_inactivity = 0.0
		if _hg:
			_hg.call("reset_timer")
	)
	camera_button.pressed.connect(func() -> void:
		_inactivity = 0.0
		if not _require_pro():
			return
		if _cam_backdrop:
			_cam_backdrop.call("toggle")
		_refresh_ui()
	)
	lens_button.pressed.connect(func() -> void:
		_inactivity = 0.0
		if _cam_backdrop:
			_cam_backdrop.call("cycle_lens")
		_refresh_ui()
	)
	buy_button.pressed.connect(func() -> void:
		if _iap:
			_iap.call("purchase_pro")
	)
	restore_button.pressed.connect(func() -> void:
		if _iap:
			_iap.call("restore_purchases")
	)
	close_paywall_button.pressed.connect(hide_paywall)
	$Root/BottomCard/Margin/VBox/CustomRow/MinusBtn.pressed.connect(func() -> void:
		_adjust_custom(-30.0)
	)
	$Root/BottomCard/Margin/VBox/CustomRow/PlusBtn.pressed.connect(func() -> void:
		_adjust_custom(30.0)
	)
	$Root/BottomCard/Margin/VBox/CustomRow/ApplyCustomBtn.pressed.connect(func() -> void:
		_inactivity = 0.0
		if _hg:
			_hg.call("set_duration", _custom_seconds)
		custom_row.visible = false
		_refresh_ui()
		call_deferred("_sync_backdrop_sizes")
	)


func _adjust_custom(delta_sec: float) -> void:
	_inactivity = 0.0
	_custom_seconds = clampf(_custom_seconds + delta_sec, 10.0, 3600.0)
	_update_custom_label()


func _update_custom_label() -> void:
	custom_value_label.text = _format_time(_custom_seconds)


func _refresh_ui() -> void:
	if _hg == null:
		return
	var dur: float = float(_hg.get("duration_seconds"))
	var matched := false
	for i in PRESETS.size():
		var active := is_equal_approx(dur, float(PRESETS[i]["seconds"]))
		if active:
			matched = true
		_style_pill(_preset_buttons[i], active)
	if _custom_toggle_btn:
		_style_pill(_custom_toggle_btn, custom_row.visible or not matched)

	var pro := _is_pro()
	var t_idx: int = int(_hg.get("active_theme_index"))
	theme_name_label.text = SandThemes.get_theme(t_idx)["name"] if pro else (SandThemes.get_theme(t_idx)["name"] + "  •  Pro unlocks all")
	for i in _theme_buttons.size():
		_style_swatch(_theme_buttons[i], SandThemes.get_theme(i)["swatch"], i == t_idx)
		_theme_buttons[i].modulate.a = 1.0 if (pro or i == 0) else 0.55

	time_label.text = _format_time(_hg.call("remaining_seconds"))
	var locked: bool = _hg.call("is_motion_locked")
	lock_button.set("locked", locked)
	lock_card.modulate.a = 1.0 if pro else 0.65
	var lock_mat := lock_backdrop.material as ShaderMaterial
	if lock_mat:
		lock_mat.set_shader_parameter("border_color",
				Color(1.0, 0.90, 0.65, 0.78) if locked else Color(1.0, 1.0, 1.0, 0.34))

	var bg_mode: int = int(_hg.get("active_bg_mode"))
	for i in _bg_buttons.size():
		_style_pill(_bg_buttons[i], int(BG_OPTIONS[i]["mode"]) == bg_mode)

	var cam_on := false
	if _cam_backdrop:
		cam_on = _cam_backdrop.call("is_enabled")
		camera_button.text = "Cam On" if cam_on else ("Camera" if pro else "Camera ★")
		_style_pill(camera_button, cam_on)
		lens_button.visible = cam_on
		if cam_on and bg_row.visible:
			bg_row.visible = false
	bg_button.visible = not cam_on
	bg_button.text = "BG" if pro else "BG ★"
	_style_pill(bg_button, bg_row.visible or bg_mode > 0)

	if _iap:
		var price_txt: String = str(_iap.call("display_price"))
		buy_button.text = ("Unlock Pro — %s" % price_txt) if not price_txt.is_empty() else "Unlock Pro"


# --- Styling Helpers ---------------------------------------------------------

func _make_pill_button(label_text: String) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.custom_minimum_size = Vector2(0, 74)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 32)
	btn.add_theme_color_override("font_color", Color(0.96, 0.96, 0.98, 0.92))
	_style_pill(btn, false)
	return btn


func _style_pill(btn: Button, active: bool) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1.0, 1.0, 1.0, 0.26) if active else Color(1.0, 1.0, 1.0, 0.08)
	sb.border_color = Color(1.0, 1.0, 1.0, 0.62) if active else Color(1.0, 1.0, 1.0, 0.18)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(37)
	btn.add_theme_stylebox_override("normal", sb)
	btn.add_theme_stylebox_override("hover", sb)
	btn.add_theme_stylebox_override("pressed", sb)


func _style_swatch(btn: Button, swatch: Color, active: bool) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = swatch
	sb.border_color = Color(1.0, 1.0, 1.0, 0.95) if active else Color(1.0, 1.0, 1.0, 0.25)
	sb.set_border_width_all(5 if active else 2)
	sb.set_corner_radius_all(37)
	btn.add_theme_stylebox_override("normal", sb)
	btn.add_theme_stylebox_override("hover", sb)
	btn.add_theme_stylebox_override("pressed", sb)


static func _format_time(seconds: float) -> String:
	var s := int(ceil(maxf(seconds, 0.0)))
	return "%02d:%02d" % [floori(s / 60.0), s % 60]

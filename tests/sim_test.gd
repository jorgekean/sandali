## Headless logic test: godot --headless -s res://tests/sim_test.gd
## Verifies full-screen vessel geometry, calibrated flow, physical inversion without
## resetting progress, tilt physics, themes, and tap-to-toggle HUD auto-hide.
extends SceneTree

var _failures := 0


func _check(cond: bool, msg: String) -> void:
	print(("  PASS  " if cond else "  FAIL  ") + msg)
	if not cond:
		_failures += 1


func _initialize() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame

	var hg: Node3D = main.get_node("Hourglass")
	var hud: CanvasLayer = main.get_node("HUD")
	hg.set_process(false)
	hud.set_process(false)

	var finished := [false]
	hg.timer_finished.connect(func() -> void: finished[0] = true)

	_check(not hud.call("is_hud_visible") and not hud.get_node("Root").visible, "HUD hidden on launch")
	_check(hg.glass_outer.mesh != null and hg.glass_outer.mesh.get_faces().size() > 0, "outer glass vessel mesh built")
	_check(hg.glass_inner.mesh != null and hg.glass_inner.mesh.get_faces().size() > 0, "inner glass vessel mesh built")
	_check(is_equal_approx(hg.remaining_seconds(), 60.0), "starts full at 60s")
	_check(hg.top_sand.mesh != null and hg.bottom_sand.mesh == null, "top pile built, bottom empty")

	# Drain 20s upright
	var dt := 1.0 / 60.0
	for _i in 20 * 60:
		hg._process(dt)
	_check(absf(hg.remaining_seconds() - 40.0) < 0.1, "after 20s upright: %.2fs left" % hg.remaining_seconds())
	_check(hg.stream_core.emitting and hg.stream_scatter.emitting, "both particle layers emitting")
	_check(hg.bottom_sand.mesh != null, "bottom conical mound appears")

	# Physically invert phone (desktop angle = PI) without resetting progress:
	# Sand tumbles smoothly from cap -> neck (~0.46s) then drains the 20s now on top!
	hg._desktop_angle = PI
	hg._desktop_rest_angle = PI
	for _i in 12:
		hg._process(dt)
	_check(not hg.top_is_draining, "inversion detected (bottom chamber now draining)")
	_check(hg._tumble_progress < 0.95, "flip triggers smooth gravity tumble (tumble=%.2f)" % hg._tumble_progress)
	for _i in 50:
		hg._process(dt)
	_check(is_equal_approx(hg._tumble_progress, 1.0), "flip tumble settles smoothly to 1.0")
	_check(absf(hg.remaining_seconds() - 19.4) < 1.2, "progress preserved on invert: %.2fs in new top" % hg.remaining_seconds())

	# Laying phone dead-flat (~2 deg off table) pauses flow; lifting slightly (~13 deg) resumes full flow
	hg._planar_strength = 0.04
	hg._simulate_flow(dt)
	_check(hg.active_flow() == 0.0, "dead-flat pauses flow (flow=%.2f)" % hg.active_flow())
	hg._planar_strength = 0.22
	hg._simulate_flow(dt)
	_check(hg.active_flow() > 0.95, "slight tilt off flat resumes flow (flow=%.2f)" % hg.active_flow())
	hg._planar_strength = 1.0

	# Tilt 45° and confirm particle stream bends toward tilted gravity
	hg._desktop_angle = deg_to_rad(45.0)
	hg._desktop_rest_angle = 0.0
	for _i in 30:
		hg._process(dt)
	var ppm := hg.stream_core.process_material as ParticleProcessMaterial
	_check(ppm != null and ppm.gravity.x > 0.5, "particle gravity bends with tilt (gx=%.2f)" % ppm.gravity.x)

	# Shake impulse: sloshes sand, emits loose grain burst, then damps back to rest
	hg.apply_shake_impulse(Vector2(8.0, 3.0))
	hg._process(dt)
	_check(hg.shake_energy() > 0.4 and absf(hg._shake_slosh) > 0.05, "shake activates slosh & agitation")
	_check(hg.shake_burst.emitting, "shake burst particles emit on shake")
	for _i in 2 * 60:
		hg._process(dt)
	_check(hg.shake_energy() == 0.0 and not hg.shake_burst.emitting, "shake energy damps back to rest")

	# Motion lock: ignores tilt & shake while draining steadily, and Flip button still works!
	hg.set_motion_locked(true)
	hg._desktop_angle = deg_to_rad(65.0)
	hg.apply_shake_impulse(Vector2(10.0, 4.0))
	for _i in 30:
		hg._process(dt)
	_check(hg.is_motion_locked() and hg.shake_energy() == 0.0, "motion lock blocks shake impulses")
	_check(absf(hg._gravity_dir.x) < 0.05, "motion lock keeps gravity steady (gx=%.3f)" % hg._gravity_dir.x)
	var before_flip: float = hg.sand_in_top
	hg.flip()
	_check(is_equal_approx(hg.sand_in_top, 1.0 - before_flip) and hg._tumble_progress == 0.0, "Flip button swaps sand & starts tumble on mobile/locked")
	hg.set_motion_locked(false)

	# Scenic background selector (0=Dark, 1=Grass, 2=Mountain, 3=Beach, 4=Rain)
	var scenic: MeshInstance3D = main.get_node("ScenicBackdrop")
	_check(not scenic.visible, "scenic backdrop hidden on default dark mode")
	for mode in [1, 2, 3, 4]:
		hg.set_background_mode(mode)
	_check(scenic.visible and hg.active_bg_mode == 4, "all 4 scenic backgrounds activate cleanly")
	hg.set_background_mode(0)
	_check(not scenic.visible, "returning to dark mode hides scenic backdrop")

	# Theme cycling across all 4 themes
	for idx in 4:
		hg.apply_theme(idx)
	_check(hg.active_theme_index == 3, "all 4 themes applied cleanly")

	# Camera passthrough starts off and toggles cleanly without crashing headless
	var cam_bg: MeshInstance3D = main.get_node("CameraBackdrop")
	_check(not cam_bg.call("is_enabled") and not cam_bg.visible, "camera passthrough off by default")
	cam_bg.call("set_enabled", true)
	cam_bg.call("set_enabled", false)
	_check(not cam_bg.call("is_enabled"), "camera passthrough toggles cleanly")

	# IAP regional pricing & Pro paywall gating
	var iap: Node = main.get_node("IAPManager")
	var iap_script := preload("res://scripts/iap_manager.gd")
	_check(iap_script.fallback_price_for_locale("en_PH") == "₱79", "Philippines price is ₱79")
	_check(iap_script.fallback_price_for_locale("en_US") == "$2.47", "US/other region price is $2.47")
	_check(not iap.call("is_pro_unlocked"), "starts on free tier by default")
	hud.call("set_hud_visible", true)
	_check(not hud.call("_require_pro") and hud.call("is_paywall_visible"), "tapping Pro feature opens Paywall when free")
	iap.call("set_pro_unlocked_for_test", true)
	_check(iap.call("is_pro_unlocked") and not hud.call("is_paywall_visible"), "unlocking Pro dismisses Paywall & grants access")

	# State persistence: save duration, theme, background, lock & sand progress, then restore cleanly
	var tmp_state := "/tmp/sandali_test_state.cfg"
	hg.state_path = tmp_state
	hg.persistence_enabled = true
	iap.state_path = tmp_state
	iap.persistence_enabled = true
	iap.call("set_pro_unlocked_for_test", true)
	hg.set_duration(300.0)
	hg.apply_theme(2)
	hg.set_background_mode(3)
	hg.set_motion_locked(true)
	hg.sand_in_top = 0.42
	hg.save_state_now()
	# Mutate away from saved values, then restore
	hg.persistence_enabled = false
	hg.set_duration(60.0)
	hg.apply_theme(0)
	hg.set_background_mode(0)
	hg.set_motion_locked(false)
	hg.sand_in_top = 1.0
	var restored: bool = hg.restore_saved_state()
	_check(restored and is_equal_approx(hg.duration_seconds, 300.0), "restored saved duration (300s)")
	_check(hg.active_theme_index == 2 and hg.active_bg_mode == 3, "restored saved theme (2) & background (3)")
	_check(hg.is_motion_locked() and absf(hg.sand_in_top - 0.42) < 0.01, "restored motion lock & sand progress")
	DirAccess.remove_absolute(tmp_state)

	# HUD toggle + 4s auto-hide
	hud.call("set_hud_visible", true)
	hud.call("set_hud_visible", true)
	_check(hud.call("is_hud_visible"), "HUD opens on toggle")
	for _i in 5 * 60:
		hud._process(dt)
	_check(not hud.call("is_hud_visible"), "HUD auto-hides after 4s of inactivity")

	print("RESULT: %s" % ("ALL PASSED" if _failures == 0 else "%d FAILED" % _failures))
	quit(1 if _failures else 0)

## Movie-maker capture driver (dev tool) for visual QA.
## Captures: upright full-screen glass/sand, tilted 30°, and tap-to-toggle HUD open.
extends Node

var _t := 0.0
var _hud_opened := false
@onready var hg: Node3D = $Main/Hourglass
@onready var hud: CanvasLayer = $Main/HUD


func _ready() -> void:
	hg.sand_in_top = 0.58  # mid-flow so both vortex funnel & conical mound show


func _process(delta: float) -> void:
	_t += delta
	if _t > 1.5 and _t < 3.5:
		hg._desktop_angle = deg_to_rad(28.0)
	elif _t >= 3.5:
		hg._desktop_angle = 0.0
	if _t > 4.2 and not _hud_opened:
		_hud_opened = true
		hud.call("set_hud_visible", true)

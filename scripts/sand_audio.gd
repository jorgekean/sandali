## Procedural pink/white noise sand-trickle audio synthesizer.
## Modulates volume and band-pass filter cutoff dynamically from `flow_rate` (0..1).
extends AudioStreamPlayer

@export_range(0.0, 0.4, 0.005) var max_gain: float = 0.11
@export var sample_rate: float = 22050.0

var target_flow: float = 0.0
var target_shake: float = 0.0

var _playback: AudioStreamGeneratorPlayback
var _rng := RandomNumberGenerator.new()
var _smoothed_flow: float = 0.0
var _smoothed_shake: float = 0.0

# Paul Kellet 3-pole pink noise filter state
var _b0: float = 0.0
var _b1: float = 0.0
var _b2: float = 0.0
# One-pole low-pass and high-pass filter states for spectral shaping
var _lp_state: float = 0.0
var _hp_state: float = 0.0
var _prev_in: float = 0.0


func _ready() -> void:
	_rng.randomize()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = sample_rate
	gen.buffer_length = 0.12
	stream = gen
	volume_db = -4.0
	# Avoid audio driver issues when running strictly headless.
	if DisplayServer.get_name() != "headless":
		play()
		_playback = get_stream_playback() as AudioStreamGeneratorPlayback


func _process(delta: float) -> void:
	_smoothed_flow = lerpf(_smoothed_flow, clampf(target_flow, 0.0, 1.0), 1.0 - exp(-10.0 * delta))
	_smoothed_shake = lerpf(_smoothed_shake, clampf(target_shake, 0.0, 1.0), 1.0 - exp(-16.0 * delta))
	if _playback == null:
		return
	var frames := _playback.get_frames_available()
	if frames <= 0:
		return

	# Modulate low-pass cutoff (1.4 kHz -> 6.8 kHz) and gain with flow + shake energy.
	var activity := clampf(_smoothed_flow + _smoothed_shake * 0.85, 0.0, 1.0)
	var lp_alpha := clampf(lerpf(0.18, 0.78, activity), 0.05, 0.94)
	var hp_alpha := 0.82
	var gain := max_gain * (pow(_smoothed_flow, 1.35) + pow(_smoothed_shake, 1.15) * 1.45)

	for _i in frames:
		if gain < 0.0002:
			_playback.push_frame(Vector2.ZERO)
			continue

		var white := _rng.randf_range(-1.0, 1.0)
		_b0 = 0.99765 * _b0 + white * 0.0990460
		_b1 = 0.96300 * _b1 + white * 0.2965164
		_b2 = 0.57000 * _b2 + white * 1.0526913
		var pink := (_b0 + _b1 + _b2 + white * 0.1848) * 0.16

		# Blend pink body with crisp white grain hiss + granular rattle bursts on shake.
		var tap_prob := 0.015 * _smoothed_flow + 0.08 * _smoothed_shake
		var grain_tap := white * (0.45 + 0.45 * _smoothed_shake) if _rng.randf() < tap_prob else 0.0
		var raw := pink * (0.62 - 0.18 * _smoothed_shake) + white * (0.22 + 0.28 * _smoothed_shake) + grain_tap

		# Band-pass shape: remove low rumble, sweep top-end brightness with flow.
		_hp_state = hp_alpha * (_hp_state + raw - _prev_in)
		_prev_in = raw
		_lp_state = lerpf(_lp_state, _hp_state, lp_alpha)

		var sample := clampf(_lp_state * gain, -0.5, 0.5)
		_playback.push_frame(Vector2(sample, sample))

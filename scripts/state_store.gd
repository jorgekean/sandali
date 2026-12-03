## Lightweight persistent state store for Sandali (saved to user://sandali_state.cfg).
## Persists duration, sand/glass theme, scenic background, motion lock, camera preference,
## and in-progress sand level across app launches and iOS backgrounding.
extends RefCounted

const DEFAULT_PATH := "user://sandali_state.cfg"
const SECTION := "sandali"


static func save_state(data: Dictionary, path: String = DEFAULT_PATH) -> int:
	var cfg := ConfigFile.new()
	# Preserve any keys not passed in this partial update.
	cfg.load(path)
	for key in data.keys():
		cfg.set_value(SECTION, String(key), data[key])
	return cfg.save(path)


static func load_state(path: String = DEFAULT_PATH) -> Dictionary:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return {}
	var out := {}
	if cfg.has_section(SECTION):
		for key in cfg.get_section_keys(SECTION):
			out[key] = cfg.get_value(SECTION, key)
	return out

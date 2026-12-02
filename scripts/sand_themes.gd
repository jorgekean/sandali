## Sand & glass visual theme presets for Hourglass3D.
extends RefCounted

const THEMES := [
	{
		"id": "desert_gold",
		"name": "Classic Desert Gold",
		"swatch": Color(0.86, 0.65, 0.36, 1.0),
		"color_amber": Color(0.85, 0.63, 0.34, 1.0),
		"color_quartz": Color(0.97, 0.87, 0.68, 1.0),
		"color_ochre": Color(0.62, 0.39, 0.18, 1.0),
		"scatter_tint": Color(1.0, 0.74, 0.38, 1.0),
		"sparkle_color": Color(1.0, 0.96, 0.85, 1.0),
		"sparkle_intensity": 1.65,
		"glass_tint": Color(0.95, 0.98, 1.0, 1.0),
		"edge_tint": Color(0.78, 0.87, 0.93, 1.0),
		"stream_color": Color(0.89, 0.68, 0.40, 1.0),
		"bg_top": Color(0.055, 0.052, 0.058, 1.0),
		"bg_horizon": Color(0.16, 0.145, 0.135, 1.0),
	},
	{
		"id": "obsidian_black",
		"name": "Obsidian Black Sand",
		"swatch": Color(0.18, 0.20, 0.24, 1.0),
		"color_amber": Color(0.13, 0.14, 0.17, 1.0),
		"color_quartz": Color(0.42, 0.46, 0.54, 1.0),
		"color_ochre": Color(0.05, 0.055, 0.07, 1.0),
		"scatter_tint": Color(0.28, 0.32, 0.40, 1.0),
		"sparkle_color": Color(0.86, 0.92, 1.0, 1.0),
		"sparkle_intensity": 2.4,
		"glass_tint": Color(0.86, 0.90, 0.96, 1.0),
		"edge_tint": Color(0.55, 0.64, 0.76, 1.0),
		"stream_color": Color(0.16, 0.18, 0.22, 1.0),
		"bg_top": Color(0.03, 0.035, 0.045, 1.0),
		"bg_horizon": Color(0.12, 0.13, 0.16, 1.0),
	},
	{
		"id": "rose_quartz",
		"name": "Rose Quartz",
		"swatch": Color(0.88, 0.62, 0.68, 1.0),
		"color_amber": Color(0.86, 0.58, 0.64, 1.0),
		"color_quartz": Color(0.99, 0.89, 0.91, 1.0),
		"color_ochre": Color(0.64, 0.36, 0.44, 1.0),
		"scatter_tint": Color(1.0, 0.72, 0.78, 1.0),
		"sparkle_color": Color(1.0, 0.94, 0.97, 1.0),
		"sparkle_intensity": 1.9,
		"glass_tint": Color(0.99, 0.94, 0.96, 1.0),
		"edge_tint": Color(0.90, 0.74, 0.80, 1.0),
		"stream_color": Color(0.89, 0.64, 0.70, 1.0),
		"bg_top": Color(0.06, 0.042, 0.052, 1.0),
		"bg_horizon": Color(0.17, 0.13, 0.145, 1.0),
	},
	{
		"id": "white_silica",
		"name": "White Silica",
		"swatch": Color(0.93, 0.93, 0.95, 1.0),
		"color_amber": Color(0.89, 0.89, 0.91, 1.0),
		"color_quartz": Color(1.0, 1.0, 1.0, 1.0),
		"color_ochre": Color(0.71, 0.73, 0.78, 1.0),
		"scatter_tint": Color(0.95, 0.97, 1.0, 1.0),
		"sparkle_color": Color(0.96, 0.99, 1.0, 1.0),
		"sparkle_intensity": 2.1,
		"glass_tint": Color(0.94, 0.98, 1.0, 1.0),
		"edge_tint": Color(0.76, 0.88, 0.96, 1.0),
		"stream_color": Color(0.93, 0.94, 0.96, 1.0),
		"bg_top": Color(0.04, 0.048, 0.06, 1.0),
		"bg_horizon": Color(0.13, 0.15, 0.18, 1.0),
	},
]


static func count() -> int:
	return THEMES.size()


static func get_theme(index: int) -> Dictionary:
	return THEMES[posmod(index, THEMES.size())]

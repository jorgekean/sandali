## Minimalist frosted-glass Lock / Unlock icon button drawn with crisp vector geometry
## so it renders identically on iOS and macOS with zero missing emoji glyphs.
extends Button

var locked: bool = false:
	set(v):
		if locked != v:
			locked = v
			queue_redraw()


func _draw() -> void:
	var c := size * 0.5
	var fg := Color(1.0, 0.94, 0.80, 0.96) if locked else Color(1.0, 1.0, 1.0, 0.82)
	var stroke := 3.6

	# Padlock shackle (closed when locked, raised & shifted slightly right when unlocked)
	var shackle_r := 11.5
	var shackle_cx := c.x if locked else (c.x + 5.0)
	var shackle_cy := c.y - 5.5 if locked else (c.y - 10.5)
	draw_arc(Vector2(shackle_cx, shackle_cy), shackle_r, PI, TAU, 24, fg, stroke, true)
	draw_line(Vector2(shackle_cx - shackle_r, shackle_cy), Vector2(shackle_cx - shackle_r, c.y - 1.0), fg, stroke, true)
	if locked:
		draw_line(Vector2(shackle_cx + shackle_r, shackle_cy), Vector2(shackle_cx + shackle_r, c.y - 1.0), fg, stroke, true)

	# Padlock body (rounded rectangle)
	var bw := 32.0
	var bh := 24.0
	var body_rect := Rect2(c.x - bw * 0.5, c.y - 2.0, bw, bh)
	var sb := StyleBoxFlat.new()
	sb.bg_color = fg if locked else Color(fg.r, fg.g, fg.b, 0.16)
	sb.border_color = fg
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(6)
	draw_style_box(sb, body_rect)

	# Keyhole dot
	var hole_col := Color(0.10, 0.11, 0.14, 0.95) if locked else fg
	draw_circle(Vector2(c.x, c.y + 10.0), 3.4, hole_col)

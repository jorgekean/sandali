## Procedural geometry for the full-screen "phone-as-hourglass" illusion.
##
## Coordinate frame:
## - Screen center (pinched neck) is at (0, 0, 0).
## - +Y is the top half of the portrait screen (Chamber A: y in [0, +half_height]).
## - -Y is the bottom half of the portrait screen (Chamber B: y in [-half_height, 0]).
## - +Z faces the viewer (front glass pane = phone screen).
##
## Both chambers share the same superellipse cross-section: a broad, gently curved
## front glass pane with thick rounded side walls flush with the screen edges,
## pinching smoothly into a thick-walled blown-glass neck at y = 0.
##
## Each sand pile is a 3D mesh with:
## 1. A front glass-contact face pressed directly against the inner front glass.
## 2. A 3D free surface (draining angle-of-repose funnel with central dimple vortex
##    in the draining chamber; conical mound with angle-of-repose slopes in the
##    receiving chamber) that tilts in real time with gravity.
extends RefCounted

const COLUMNS := 80
const FRONT_ROWS := 22
const TOP_RINGS := 12
const SOLVE_ITERATIONS := 22
## Superellipse exponent (higher = flatter front pane, rounder side bevels).
const SECTION_POWER := 4.5

var half_height: float
var bulb_radius: float
var neck_radius: float
var wall_thickness: float
var neck_wall_extra: float
var neck_wall_width: float
var depth_ratio: float

var _xs := PackedFloat32Array()
var _y_wall := PackedFloat32Array()  # lowest |y| of cavity at column x
var _dx := 0.0
var _chamber_area := 0.0


func _init(
		p_half_height: float = 0.89,
		p_bulb_radius: float = 0.505,
		p_neck_radius: float = 0.092,
		p_wall: float = 0.022,
		p_neck_wall_extra: float = 0.048,
		p_neck_wall_width: float = 0.10,
		p_depth_ratio: float = 0.36
) -> void:
	half_height = p_half_height
	bulb_radius = p_bulb_radius
	neck_radius = p_neck_radius
	wall_thickness = p_wall
	neck_wall_extra = p_neck_wall_extra
	neck_wall_width = p_neck_wall_width
	depth_ratio = p_depth_ratio
	_build_columns()


# --- Vessel Profile ----------------------------------------------------------

## Outer half-width of the glass vessel at height y.
func outer_radius(y: float) -> float:
	var t := clampf(absf(y) / half_height, 0.0, 1.0)
	# Smooth pinch around y = 0, expanding to full screen width by |y| = 0.56 * H.
	var u := minf(t / 0.56, 1.0)
	var s := pow(sin(u * PI * 0.5), 1.65)
	return neck_radius + (bulb_radius - neck_radius) * s


## Glass wall thickness: thickens substantially around the central pinched neck.
func wall_at(y: float) -> float:
	var k := y / neck_wall_width
	return wall_thickness + neck_wall_extra * exp(-k * k)


## Inner cavity half-width at height y.
func inner_radius(y: float) -> float:
	return maxf(outer_radius(y) - wall_at(y), 0.022)


func outer_depth(y: float) -> float:
	return depth_ratio * outer_radius(y)


func inner_depth(y: float) -> float:
	return maxf(outer_depth(y) - wall_at(y) * 0.65, 0.014)


## Z coordinate of the inner front glass wall at (x, y).
func front_z(x: float, y: float) -> float:
	var r := inner_radius(y)
	var q := clampf(absf(x) / r, 0.0, 1.0)
	return inner_depth(y) * pow(maxf(0.0, 1.0 - pow(q, SECTION_POWER)), 1.0 / SECTION_POWER) * 0.965


func chamber_area() -> float:
	return _chamber_area


# --- Column Integration ------------------------------------------------------

func _build_columns() -> void:
	var r_max := inner_radius(half_height) * 0.996
	_xs.resize(COLUMNS)
	_y_wall.resize(COLUMNS)
	_dx = 2.0 * r_max / float(COLUMNS - 1)
	_chamber_area = 0.0
	for i in COLUMNS:
		var x := -r_max + _dx * float(i)
		_xs[i] = x
		_y_wall[i] = _wall_height(absf(x))
		_chamber_area += (half_height - _y_wall[i]) * _dx


## Smallest y >= 0 where inner_radius(y) >= ax.
func _wall_height(ax: float) -> float:
	if ax <= inner_radius(0.0):
		return 0.0
	var lo := 0.0
	var hi := half_height
	for _i in 26:
		var mid := (lo + hi) * 0.5
		if inner_radius(mid) < ax:
			lo = mid
		else:
			hi = mid
	return hi


# --- Granular Angle-of-Repose Surfaces (Gravity Frame: +Y = up) --------------

## Draining chamber surface: tilted level with a central vortex funnel dimple
## sloping at the granular angle of repose (`repose_tan`) above the neck.
static func draining_surface(x: float, z: float, level: float, dimple: float, slope: float, repose_tan: float, z_slope: float = 0.0) -> float:
	var r_vortex := sqrt(x * x + z * z * 1.4)
	var funnel := minf(0.0, -dimple + repose_tan * r_vortex)
	return level + slope * x + z_slope * z + funnel


## Receiving chamber surface: conical mound peaking at (peak_x, peak) with
## angle-of-repose slopes, shifted and tilted by gravity.
static func receiving_surface(x: float, z: float, peak: float, peak_x: float, slope: float, repose_tan: float, z_slope: float = 0.0) -> float:
	var r_mound := sqrt((x - peak_x) * (x - peak_x) + z * z * 1.25)
	return peak + slope * x + z_slope * z - repose_tan * r_mound


func _draining_area(level: float, dimple: float, slope: float, repose_tan: float) -> float:
	var a := 0.0
	for i in COLUMNS:
		var b := _y_wall[i]
		var y := draining_surface(_xs[i], 0.0, level, dimple, slope, repose_tan)
		a += clampf(y - b, 0.0, half_height - b)
	return a * _dx


func _receiving_area(peak: float, peak_x: float, slope: float, repose_tan: float) -> float:
	var a := 0.0
	for i in COLUMNS:
		var top := -_y_wall[i]
		var y := receiving_surface(_xs[i], 0.0, peak, peak_x, slope, repose_tan)
		a += clampf(y + half_height, 0.0, top + half_height)
	return a * _dx


func solve_draining(area: float, dimple: float, slope: float, repose_tan: float) -> float:
	var lo := -half_height - 1.5
	var hi := half_height + 1.5
	for _i in SOLVE_ITERATIONS:
		var mid := (lo + hi) * 0.5
		if _draining_area(mid, dimple, slope, repose_tan) < area:
			lo = mid
		else:
			hi = mid
	return (lo + hi) * 0.5


func solve_receiving(area: float, peak_x: float, slope: float, repose_tan: float) -> float:
	var lo := -half_height - 1.5
	var hi := half_height + 1.5
	for _i in SOLVE_ITERATIONS:
		var mid := (lo + hi) * 0.5
		if _receiving_area(mid, peak_x, slope, repose_tan) < area:
			lo = mid
		else:
			hi = mid
	return (lo + hi) * 0.5


## Highest point of the receiving mound (in gravity frame, y in [-half_height, 0]).
func receiving_apex_y(peak: float, peak_x: float, slope: float, repose_tan: float) -> float:
	var m := -half_height
	for i in COLUMNS:
		var y := minf(receiving_surface(_xs[i], 0.0, peak, peak_x, slope, repose_tan), -_y_wall[i])
		if y > m:
			m = y
	return m


# --- Sand Meshes (3D Front Wall + 3D Free Surface) ---------------------------

## Builds either the draining (yl in [y_wall, +H]) or receiving (yl in [-H, -y_wall])
## 3D sand pile. `gravity_sign` is +1 when gravity points -Y, and -1 when inverted (+Y).
## `fall_offset` (0..1) smoothly slides/tumbles the sand from the opposite end of its
## chamber during a physical flip while conforming every vertex to the curved glass walls.
func build_sand_pile(
		is_draining: bool,
		gravity_sign: float,
		param: float,
		dimple_or_peak_x: float,
		slope: float,
		repose_tan: float,
		z_slope: float = 0.0,
		fall_offset: float = 0.0
) -> ArrayMesh:
	var world_sign := gravity_sign
	var flip_winding := world_sign < 0.0
	var fall := clampf(fall_offset, 0.0, 1.0)

	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	# 1. Front glass-contact face (COLUMNS x (FRONT_ROWS + 1))
	var front_count := COLUMNS * (FRONT_ROWS + 1)
	verts.resize(front_count)
	uvs.resize(front_count)
	colors.resize(front_count)

	var top_yl := PackedFloat32Array()
	var bot_yl := PackedFloat32Array()
	top_yl.resize(COLUMNS)
	bot_yl.resize(COLUMNS)

	for i in COLUMNS:
		var x := _xs[i]
		var b_rest := _y_wall[i] if is_draining else -half_height
		var c_rest := half_height if is_draining else -_y_wall[i]
		var z_est := front_z(x, clampf(param, -half_height, half_height))
		var s := draining_surface(x, z_est * 0.75, param, dimple_or_peak_x, slope, repose_tan, z_slope) if is_draining \
				else receiving_surface(x, z_est * 0.75, param, dimple_or_peak_x, slope, repose_tan, z_slope)
		var t_rest := clampf(s, b_rest, c_rest)

		# During a flip tumble (fall > 0), shift the sand column upward toward the chamber ceiling
		# (from cap -> neck for draining, or from neck -> cap for receiving) while preserving column height.
		var col_h := maxf(0.0, t_rest - b_rest)
		var shift := (c_rest - t_rest) * fall
		var b := clampf(b_rest + shift, _y_wall[i] if is_draining else -half_height, c_rest)
		var t := clampf(b + col_h, b, c_rest)
		bot_yl[i] = b
		top_yl[i] = t

		for j in FRONT_ROWS + 1:
			# Concentrate rows near the free surface for crisp ridge shading.
			var f := 1.0 - pow(1.0 - float(j) / float(FRONT_ROWS), 1.65)
			var yl := lerpf(b, t, f)
			var yw := yl * world_sign
			var r_in := inner_radius(yw) * 0.992
			var x_clamped := clampf(x, -r_in, r_in)
			var zf := front_z(x_clamped, yw)
			var idx := j * COLUMNS + i
			verts[idx] = Vector3(x_clamped, yw, zf)
			var wall_dist := clampf(1.0 - absf(x_clamped) / maxf(r_in, 0.001), 0.0, 1.0)
			var depth_below := maxf(0.0, t - yl)
			uvs[idx] = Vector2(wall_dist, depth_below)
			# Color.r = 1.0 (pressed against front glass), Color.g = proximity to free-surface ridge
			colors[idx] = Color(1.0, clampf(1.0 - depth_below * 8.0, 0.0, 1.0), 0.0, 1.0)

	for j in FRONT_ROWS:
		for i in COLUMNS - 1:
			var a0 := j * COLUMNS + i
			var a1 := a0 + 1
			var b0 := a0 + COLUMNS
			var b1 := b0 + 1
			if flip_winding:
				_push_quad(indices, a0, a1, b0, a1, b1, b0)
			else:
				_push_quad(indices, a0, b0, a1, a1, b0, b1)

	# 2. 3D Free surface spanning from front glass (+zf) to rear glass (-zf)
	var base_idx := verts.size()
	var surf_count := COLUMNS * (TOP_RINGS + 1)
	verts.resize(base_idx + surf_count)
	uvs.resize(base_idx + surf_count)
	colors.resize(base_idx + surf_count)

	for i in COLUMNS:
		var x := _xs[i]
		var b := bot_yl[i]
		var c := half_height if is_draining else -_y_wall[i]
		var y_front := top_yl[i]
		var shift := maxf(0.0, y_front - clampf(
			draining_surface(x, 0.0, param, dimple_or_peak_x, slope, repose_tan, z_slope) if is_draining \
			else receiving_surface(x, 0.0, param, dimple_or_peak_x, slope, repose_tan, z_slope),
			_y_wall[i] if is_draining else -half_height, c
		)) * fall
		var r_front := inner_radius(y_front * world_sign) * 0.992
		var x_front := clampf(x, -r_front, r_front)
		var zf := front_z(x_front, y_front * world_sign)

		for r in TOP_RINGS + 1:
			var frac := float(r) / float(TOP_RINGS)  # 0 at front glass, 1 at back glass
			var z := lerpf(zf, -zf, frac)
			var s := (draining_surface(x_front, z, param, dimple_or_peak_x, slope, repose_tan, z_slope) if is_draining \
					else receiving_surface(x_front, z, param, dimple_or_peak_x, slope, repose_tan, z_slope)) + shift
			var yl := clampf(s, b, c)
			var yw := yl * world_sign
			var r_in := inner_radius(yw) * 0.992
			var xc := clampf(x_front, -r_in, r_in)
			var z_max := front_z(xc, yw)
			z = clampf(z, -z_max, z_max)

			var idx := base_idx + r * COLUMNS + i
			verts[idx] = Vector3(xc, yw, z)
			var wall_dist := clampf(1.0 - absf(xc) / maxf(r_in, 0.001), 0.0, 1.0)
			uvs[idx] = Vector2(wall_dist, 0.0)
			colors[idx] = Color(clampf(1.0 - frac * 5.0, 0.0, 1.0), 1.0, frac, 1.0)

	for r in TOP_RINGS:
		for i in COLUMNS - 1:
			var a0 := base_idx + r * COLUMNS + i
			var a1 := a0 + 1
			var b0 := a0 + COLUMNS
			var b1 := b0 + 1
			if flip_winding:
				_push_quad(indices, a0, a1, b0, a1, b1, b0)
			else:
				_push_quad(indices, a0, b0, a1, a1, b0, b1)

	var normals := _compute_normals(verts, indices)
	return _make_mesh(verts, normals, indices, uvs, colors)


# --- Glass Vessel Mesh -------------------------------------------------------

## Revolved thick-walled glass with superellipse cross-section.
## UV.x = signed x / r_out (edges at ±1), UV.y = local wall thickness ratio (highest at neck).
func build_glass_mesh(inner: bool, rings: int = 200, segments: int = 96) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var e := 2.0 / SECTION_POWER

	for i in rings + 1:
		var tt := float(i) / float(rings)
		# Cluster rings tightly around y = 0 where neck curvature is sharpest.
		var s := tt * 2.0 - 1.0
		var y := half_height * signf(s) * pow(absf(s), 1.55)
		var r_out := outer_radius(y)
		var r_in := inner_radius(y)
		var r := r_in if inner else r_out
		var d := inner_depth(y) if inner else outer_depth(y)
		var wall_ratio := clampf(1.0 - r_in / r_out, 0.0, 1.0)

		for j in segments:
			var a := TAU * float(j) / float(segments)
			var ca := cos(a)
			var sa := sin(a)
			var x := r * signf(ca) * pow(absf(ca), e)
			var z := d * signf(sa) * pow(absf(sa), e)
			verts.append(Vector3(x, y, z))
			uvs.append(Vector2(x / maxf(r_out, 0.001), wall_ratio))

	var indices := PackedInt32Array()
	for i in rings:
		for j in segments:
			var j1 := (j + 1) % segments
			var a0 := i * segments + j
			var a1 := i * segments + j1
			var b0 := a0 + segments
			var b1 := (i + 1) * segments + j1
			if inner:
				_push_quad(indices, a0, b0, a1, a1, b0, b1)
			else:
				_push_quad(indices, a0, a1, b0, a1, b1, b0)

	return _make_mesh(verts, _compute_normals(verts, indices), indices, uvs, PackedColorArray())


# --- Helpers -----------------------------------------------------------------

static func _push_quad(indices: PackedInt32Array, i0: int, i1: int, i2: int,
		i3: int, i4: int, i5: int) -> void:
	indices.append(i0)
	indices.append(i1)
	indices.append(i2)
	indices.append(i3)
	indices.append(i4)
	indices.append(i5)


static func _compute_normals(verts: PackedVector3Array, indices: PackedInt32Array) -> PackedVector3Array:
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	for i in range(0, indices.size(), 3):
		var i0 := indices[i]
		var i1 := indices[i + 1]
		var i2 := indices[i + 2]
		var n := (verts[i2] - verts[i0]).cross(verts[i1] - verts[i0])
		normals[i0] = normals[i0] + n
		normals[i1] = normals[i1] + n
		normals[i2] = normals[i2] + n
	for i in normals.size():
		var n := normals[i]
		normals[i] = n.normalized() if n.length_squared() > 1e-14 else Vector3.BACK
	return normals


static func _make_mesh(
		verts: PackedVector3Array,
		normals: PackedVector3Array,
		indices: PackedInt32Array,
		uvs: PackedVector2Array,
		colors: PackedColorArray
) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	if not uvs.is_empty():
		arrays[Mesh.ARRAY_TEX_UV] = uvs
	if not colors.is_empty():
		arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

extends Node3D
# Godot 4: attach to an empty Node3D and press F6.
# WASD move, Shift run, Space jump/swim, mouse look, Esc frees the mouse.

const SIZE := 400.0      # world width in metres
const CELL := 2.0        # ground detail, smaller = smoother
const TREES := 800
const ROCKS := 220

var noise := FastNoiseLite.new()
var rng := RandomNumberGenerator.new()
var player: CharacterBody3D
var cam: Camera3D

func _ready() -> void:
	noise.seed = 7       # change for a different world
	noise.frequency = 0.012
	rng.seed = 7
	_sky()
	_terrain()
	_water()
	_trees()
	_rocks()
	_cover()
	_birds()
	_fish()
	_butterflies()
	_player()
	_hud()

func height_at(x: float, z: float) -> float:
	# negative z is inland (woods), positive z is the sea
	var coast := -z + noise.get_noise_2d(x, 0.0) * 30.0
	var h := clampf(coast * 0.07, -8.0, 9.0)
	h += noise.get_noise_2d(x, z) * 14.0 * smoothstep(20.0, 100.0, coast)
	h += noise.get_noise_2d(x * 6.0, z * 6.0) * 0.5
	if coast > 0.0:
		h = maxf(h, minf(coast * 0.05, 0.8))
	return h

func _textured(color := Color.WHITE) -> StandardMaterial3D:
	var tex := NoiseTexture2D.new()
	tex.seamless = true
	var n := FastNoiseLite.new()
	n.frequency = 0.08
	tex.noise = n
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.7, 0.7, 0.7))
	ramp.set_color(1, Color.WHITE)
	tex.color_ramp = ramp
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.albedo_texture = tex
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE * 0.2
	m.roughness = 1.0
	return m

func _terrain() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := int(SIZE / CELL)
	for i in count:
		for j in count:
			var x := -SIZE / 2 + i * CELL
			var z := -SIZE / 2 + j * CELL
			var a := Vector3(x, height_at(x, z), z)
			var b := Vector3(x + CELL, height_at(x + CELL, z), z)
			var c := Vector3(x + CELL, height_at(x + CELL, z + CELL), z + CELL)
			var d := Vector3(x, height_at(x, z + CELL), z + CELL)
			for v in [a, b, c, a, c, d]:
				st.add_vertex(v)
	st.generate_normals()     # shared corners give smooth slopes
	var mesh := st.commit()
	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	var n := FastNoiseLite.new()
	n.frequency = 0.02
	n.fractal_octaves = 5
	tex.noise = n
	var mat := _shader("""
shader_type spatial;
uniform sampler2D grain : repeat_enable, filter_linear_mipmap;
varying vec3 wp;
void vertex() {
	wp = VERTEX;
}
void fragment() {
	float big = texture(grain, wp.xz * 0.006).r;
	float mid = texture(grain, wp.xz * 0.035).r;
	float fine = texture(grain, wp.xz * 0.21).r;
	float ripple = sin(wp.z * 3.0 + mid * 14.0) * 0.035;
	vec3 sand = vec3(0.87, 0.76, 0.54) + ripple;
	vec3 col = mix(sand * vec3(0.66, 0.62, 0.58), sand, smoothstep(0.1, 0.7, wp.y));
	float grassy = smoothstep(1.1, 2.0, wp.y + (mid - 0.5) * 3.0);
	vec3 grass = mix(vec3(0.19, 0.33, 0.11), vec3(0.45, 0.55, 0.2), smoothstep(0.3, 0.7, mid));
	grass = mix(grass, vec3(0.12, 0.38, 0.19), smoothstep(0.55, 0.72, big));
	col = mix(col, grass, grassy);
	col = mix(col, vec3(0.45, 0.43, 0.4), smoothstep(8.0, 10.0, wp.y + mid * 2.0));
	ALBEDO = pow(col * (0.7 + 0.6 * fine), vec3(2.2));
	ROUGHNESS = 1.0;
}
""")
	mat.set_shader_parameter("grain", tex)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	add_child(mi)
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = mesh.create_trimesh_shape()
	body.add_child(shape)
	add_child(body)

func _shader(code: String) -> ShaderMaterial:
	var s := Shader.new()
	s.code = code
	var m := ShaderMaterial.new()
	m.shader = s
	return m

func _water() -> void:
	var img := Image.create_empty(401, 401, false, Image.FORMAT_RF)
	for x in 401:
		for z in 401:
			img.set_pixel(x, z, Color(height_at(x - 200.0, z - 200.0), 0, 0))
	var plane := PlaneMesh.new()
	plane.size = Vector2(800, 800)
	plane.subdivide_width = 260
	plane.subdivide_depth = 260
	var mat := _shader("""
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D bed : filter_linear, repeat_disable;
varying vec3 wp;
void vertex() {
	float deep = -textureLod(bed, VERTEX.xz / 401.0 + 0.5, 0.0).r;
	float amp = clamp(deep * 0.35, 0.08, 1.0);
	VERTEX.y += (sin(VERTEX.z * 0.32 + TIME * 1.8) * 0.3
		+ sin(VERTEX.x * 0.21 + VERTEX.z * 0.11 + TIME * 1.2) * 0.2
		+ sin((VERTEX.x - VERTEX.z) * 0.6 + TIME * 2.6) * 0.08) * amp;
	wp = VERTEX;
}
void fragment() {
	float deep = -texture(bed, wp.xz / 401.0 + 0.5).r;
	NORMAL = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	vec3 col = mix(vec3(0.0, 0.30, 0.33), vec3(0.004, 0.07, 0.20), smoothstep(0.4, 6.0, deep));
	float wobble = sin(wp.x * 0.7 + TIME) * sin(wp.z * 0.9 - TIME * 0.7);
	float edge = 1.0 - smoothstep(0.03, 0.28, deep + wobble * 0.1);
	float band = smoothstep(0.94, 1.0, sin(deep * 7.0 + TIME * 2.0 + wobble * 2.0))
		* (1.0 - smoothstep(0.3, 1.0, deep)) * 0.6;
	float foam = clamp(edge + band, 0.0, 1.0);
	ALBEDO = mix(col, vec3(0.9), foam);
	ALPHA = max(mix(0.5, 0.93, smoothstep(0.0, 3.5, deep)), foam);
	ROUGHNESS = 0.25;
	SPECULAR = 0.25;
}
""")
	mat.set_shader_parameter("bed", ImageTexture.create_from_image(img))
	var mi := MeshInstance3D.new()
	mi.mesh = plane
	mi.material_override = mat
	add_child(mi)

# adds a coloured, optionally lumpy, shape to a model being built
func _add(st: SurfaceTool, src: Mesh, xf: Transform3D, col: Color, lumpy := 0.0) -> void:
	for v in src.get_faces():
		st.set_color(col)
		st.add_vertex(xf * (v * (1.0 + noise.get_noise_3dv(v * 80.0) * lumpy)))

func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	return st

func _finish(st: SurfaceTool) -> ArrayMesh:
	st.generate_normals()
	return st.commit()

func _cyl(bottom: float, top: float, h: float, sides := 7) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.bottom_radius = bottom
	c.top_radius = top
	c.height = h
	c.radial_segments = sides
	c.rings = 1
	return c

func _ball(r: float) -> SphereMesh:
	var b := SphereMesh.new()
	b.radius = r
	b.height = r * 2.0
	b.radial_segments = 8
	b.rings = 4
	return b

func _at(x: float, y: float, z: float) -> Transform3D:
	return Transform3D(Basis(), Vector3(x, y, z))

func _scatter(mesh: Mesh, mat: Material, list: Array) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = list.size()
	for i in list.size():
		mm.set_instance_transform(i, list[i])
		var shade := rng.randf_range(0.8, 1.15)
		mm.set_instance_color(i, Color(shade, shade, shade * rng.randf_range(0.85, 1.05)))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	add_child(mi)
	return mi

func _solid(shape: Shape3D, pos: Vector3) -> void:
	var body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	body.position = pos
	add_child(body)

func _spots(amount: int, min_y: float, max_y := 100.0) -> Array:
	var list := []
	while list.size() < amount:
		var x := rng.randf_range(-SIZE / 2 + 4, SIZE / 2 - 4)
		var z := rng.randf_range(-SIZE / 2 + 4, SIZE / 2 - 4)
		var y := height_at(x, z)
		if y < min_y or y > max_y:
			continue
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.7, 1.5))
		list.append(Transform3D(b, Vector3(x, y - 0.3, z)))
	return list

# a tapered limb running from one point to another
func _limb(st: SurfaceTool, from: Vector3, to: Vector3, r0: float, r1: float, col: Color) -> void:
	var dir := to - from
	var turn := Basis(Quaternion(Vector3.UP, dir.normalized()))
	_add(st, _cyl(r0, r1, dir.length(), 6), Transform3D(turn, (from + to) / 2.0), col)

# one pointed, slightly folded leaf
func _leaf(st: SurfaceTool, xf: Transform3D, col: Color, length: float, width: float) -> void:
	var tip := Vector3(0, 0, length)
	var left := Vector3(-width / 2.0, width * 0.15, length * 0.45)
	var right := Vector3(width / 2.0, width * 0.15, length * 0.45)
	st.set_color(col)
	for v in [Vector3.ZERO, left, tip, Vector3.ZERO, tip, right]:
		st.add_vertex(xf * v)

func _any_turn(tilt: float) -> Basis:
	return Basis.from_euler(Vector3(rng.randf_range(-tilt, tilt), rng.randf() * TAU, rng.randf_range(-tilt, tilt)))

func _pine() -> ArrayMesh:
	var st := _begin()
	var bark := Color(0.33, 0.23, 0.16)
	var h := rng.randf_range(7.0, 9.5)
	_limb(st, Vector3.ZERO, Vector3(0, h, 0), 0.32, 0.05, bark)
	var y := rng.randf_range(1.6, 2.6)
	var turn := 0.0
	while y < h - 0.4:       # separate, uneven branches instead of stacked cones
		var reach := (h - y) * 0.38 + 0.4
		for i in 5:
			var a := turn + i * TAU / 5.0 + rng.randf_range(-0.35, 0.35)
			var out := Vector3(cos(a), 0, sin(a)) * reach * rng.randf_range(0.65, 1.15)
			var base := Vector3(0, y + rng.randf_range(-0.25, 0.25), 0)
			var tip := base + out + Vector3.DOWN * reach * 0.3
			var col := Color(0.14, 0.27, 0.17).lightened(rng.randf() * 0.12)
			_limb(st, base, tip, 0.07, 0.01, bark)
			for k in 7:      # needle sprays along the branch
				var at := base.lerp(tip, (k + 1) / 7.0)
				for side in [-1.0, 1.0]:
					var yaw: float = atan2(out.x, out.z) + side * rng.randf_range(0.6, 1.3)
					var spray := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, rng.randf_range(0.0, 0.5))
					_leaf(st, Transform3D(spray, at), col.lightened(rng.randf() * 0.1), reach * 0.34 + 0.2, 0.3)
		turn += 0.7
		y += rng.randf_range(0.5, 0.75)
	for k in 40:
		var up := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf_range(-1.2, -0.3))
		_leaf(st, Transform3D(up, Vector3(0, h - rng.randf_range(0.0, 0.9), 0)), Color(0.18, 0.33, 0.2), 0.7, 0.2)
	return _finish(st)

func _oak(leaf := Color(0.27, 0.42, 0.17)) -> ArrayMesh:
	var st := _begin()
	var bark := Color(0.36, 0.27, 0.2)
	var fork := Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(2.0, 3.0), rng.randf_range(-0.3, 0.3))
	_limb(st, Vector3.ZERO, fork, 0.45, 0.28, bark)
	var count := rng.randi_range(3, 5)
	for i in count:
		var a := i * TAU / count + rng.randf_range(-0.5, 0.5)
		var end := fork + Vector3(cos(a) * rng.randf_range(0.8, 2.0), rng.randf_range(1.0, 2.8), sin(a) * rng.randf_range(0.8, 2.0))
		_limb(st, fork, end, 0.22, 0.07, bark)
		for j in 3:          # small flattened leaf clumps
			var offset := Vector3(rng.randf_range(-0.9, 0.9), rng.randf_range(-0.2, 0.8), rng.randf_range(-0.9, 0.9))
			for k in 45:     # a loose bunch of single leaves
				var spread := Vector3(rng.randfn(0.0, 0.45), rng.randfn(0.0, 0.3), rng.randfn(0.0, 0.45))
				_leaf(st, Transform3D(_any_turn(0.9), end + offset + spread), leaf.lightened(rng.randf() * 0.25), 0.45, 0.28)
	return _finish(st)

func _palm() -> ArrayMesh:
	var st := _begin()
	var h := rng.randf_range(6.0, 8.0)
	var lean := rng.randf_range(0.8, 2.2)
	for i in 16:       # smooth curved trunk with rings
		var u := i / 16.0
		var v := (i + 1) / 16.0
		var from := Vector3(lean * u * u, h * u, 0)
		var to := Vector3(lean * v * v, h * v, 0)
		var r := lerpf(0.34, 0.17, u)
		var bark := Color(0.62, 0.5, 0.34) if i % 2 == 0 else Color(0.5, 0.39, 0.26)
		_limb(st, from, to, r * 1.12, r * 0.9, bark)
	var crown := Vector3(lean, h, 0)
	for i in 13:       # long arching fronds
		var turn := Basis(Vector3.UP, i * TAU / 13.0 + rng.randf_range(-0.2, 0.2))
		var lift := rng.randf_range(0.2, 1.1)
		var from := crown
		var green := Color(0.17, 0.46, 0.14).lerp(Color(0.45, 0.66, 0.16), rng.randf())
		for j in 10:
			var angle := lift - j * 0.19
			var dir: Vector3 = turn * Vector3(cos(angle), sin(angle), 0)
			var to := from + dir * 0.4
			_limb(st, from, to, 0.04, 0.03, Color(0.55, 0.6, 0.2))
			var across := dir.cross(Vector3.UP).normalized()
			var length := 0.35 + sin((j + 0.5) / 10.0 * PI) * 0.9
			for side in [-1.0, 1.0]:
				for k in 2:
					var out: Vector3 = (across * side + dir * 0.8 + Vector3.DOWN * 0.45).normalized()
					var at := from.lerp(to, k * 0.5)
					_leaf(st, Transform3D(Basis.looking_at(out, Vector3.UP, true), at), green, length, 0.17)
			from = to
	for i in 5:
		var a := i * TAU / 5.0
		_add(st, _ball(0.22), Transform3D(Basis(), crown + Vector3(cos(a) * 0.28, -0.28, sin(a) * 0.28)), Color(0.45, 0.55, 0.15))
	return _finish(st)

func _trees() -> void:
	var mat := _shader("""
shader_type spatial;
render_mode cull_disabled;
void vertex() {
	float phase = MODEL_MATRIX[3].x + MODEL_MATRIX[3].z;
	VERTEX.x += sin(TIME * 1.3 + phase) * 0.015 * max(VERTEX.y - 1.5, 0.0);
}
void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2));
	ROUGHNESS = 1.0;
}
""")
	var kinds := []
	for i in 4:
		kinds.append([_pine(), _grove(TREES / 8, 2.0)])
		kinds.append([_oak(), _grove(TREES / 8, 1.2)])
	for i in 3:
		kinds.append([_palm(), _spots(28, 0.4, 1.5)])
	kinds.append([_oak(Color(0.93, 0.52, 0.68)), _grove(70, 1.8)])
	for kind in kinds:
		_scatter(kind[0], mat, kind[1])
		for t in kind[1]:
			trunks.append(t.origin)
			var shape := CylinderShape3D.new()
			shape.radius = 0.4
			shape.height = 4.0
			_solid(shape, t.origin + Vector3.UP * 2.0)

func _rock() -> ArrayMesh:
	var st := _begin()
	var squash := Transform3D(Basis().scaled(Vector3(1.3, 0.8, 1.0)), Vector3(0, 0.4, 0))
	_add(st, _ball(1.0), squash, Color(0.56, 0.52, 0.45), 1.3)
	_add(st, _ball(0.55), _at(1.2, 0.2, 0.4), Color(0.45, 0.42, 0.36), 1.3)
	return _finish(st)

# trees that bunch together, with clearings, slight leans and mixed ages
func _grove(amount: int, min_y: float) -> Array:
	var list := []
	while list.size() < amount:
		for t in _spots(amount, min_y):
			var p: Vector3 = t.origin
			if noise.get_noise_2d(p.x * 3.0 + 500.0, p.z * 3.0) < -0.02 and rng.randf() > 0.06:
				continue
			var lean := Basis(Vector3.RIGHT, rng.randf_range(-0.07, 0.07)) * Basis(Vector3.BACK, rng.randf_range(-0.07, 0.07))
			var age := Basis().scaled(Vector3(1.0, rng.randf_range(0.8, 1.2), 1.0))
			list.append(Transform3D(lean * t.basis * age, p))
			if list.size() == amount:
				break
	return list

func _rocks() -> void:
	var mat := _textured()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	var list := _spots(ROCKS, -2.0)
	_scatter(_rock(), mat, list)
	for t in list:
		var shape := SphereShape3D.new()
		shape.radius = 0.9 * t.basis.get_scale().x
		_solid(shape, t.origin + Vector3.UP * 0.3)

# grass tufts and fallen leaves
func _cover() -> void:
	var mat := _shader("""
shader_type spatial;
render_mode cull_disabled;
void vertex() {
	float phase = MODEL_MATRIX[3].x * 0.7 + MODEL_MATRIX[3].z;
	VERTEX.x += sin(TIME * 2.0 + phase) * 0.12 * VERTEX.y;
}
void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2));
	ROUGHNESS = 1.0;
}
""")
	var tuft := _begin()
	for i in 14:
		var up := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf_range(-1.5, -0.9))
		var root := Vector3(rng.randf_range(-0.3, 0.3), 0, rng.randf_range(-0.3, 0.3))
		_leaf(tuft, Transform3D(up, root), Color(0.3, 0.48, 0.14).lightened(rng.randf() * 0.25), rng.randf_range(0.35, 0.7), 0.1)
	var fern := _begin()
	for i in 9:
		var turn := Basis(Vector3.UP, i * TAU / 9.0 + rng.randf_range(-0.2, 0.2))
		for k in 7:
			var u := k / 7.0
			var at: Vector3 = turn * Vector3(0, sin(u * 2.6) * 0.6, u * 1.2)
			for side in [-1.0, 1.0]:
				var yaw: float = side * 1.1
				_leaf(fern, Transform3D(turn * Basis(Vector3.UP, yaw), at), Color(0.18, 0.4, 0.13).lightened(u * 0.2), 0.45 * (1.0 - u * 0.6), 0.12)
	var bush := _begin()
	for i in 160:
		var at := Vector3(rng.randfn(0.0, 0.28), absf(rng.randfn(0.1, 0.22)), rng.randfn(0.0, 0.28))
		_leaf(bush, Transform3D(_any_turn(0.9), at), Color(0.2, 0.36, 0.12).lightened(rng.randf() * 0.25), 0.32, 0.22)
	var flower := _begin()
	for i in 7:
		var root := Vector3(rng.randf_range(-0.6, 0.6), 0, rng.randf_range(-0.6, 0.6))
		var head := root + Vector3.UP * rng.randf_range(0.3, 0.55)
		_limb(flower, root, head, 0.015, 0.012, Color(0.25, 0.45, 0.15))
		var petal: Color = [Color(1, 0.95, 0.85), Color(1, 0.8, 0.15), Color(0.65, 0.45, 0.95)][i % 3]
		for k in 6:
			_leaf(flower, Transform3D(Basis(Vector3.UP, k * TAU / 6.0), head), petal, 0.13, 0.09)
	var shroom := _begin()
	for i in 6:
		var root := Vector3(rng.randf_range(-0.5, 0.5), 0, rng.randf_range(-0.5, 0.5))
		var size := rng.randf_range(0.5, 1.2)
		_add(shroom, _cyl(0.07 * size, 0.05 * size, 0.35 * size), _at(root.x, 0.17 * size, root.z), Color(0.95, 0.92, 0.82))
		_add(shroom, _cyl(0.24 * size, 0.04 * size, 0.18 * size, 9), _at(root.x, 0.42 * size, root.z), Color(0.85, 0.1, 0.08))
	for item in [[_finish(tuft), _spots(9000, 1.9)], [_finish(fern), _spots(1100, 2.2)], [_finish(bush), _spots(700, 2.0)],
			[_finish(flower), _spots(1500, 1.7)], [_finish(shroom), _spots(450, 2.0)]]:
		var list: Array = item[1]
		for i in list.size():
			var t: Transform3D = list[i]
			t.origin.y += 0.32
			list[i] = t
		_scatter(item[0], mat, list).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _sky() -> void:
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, 35, 0)
	sun.shadow_enabled = true
	add_child(sun)
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = _clouds()
	# volumetric fog needs the Forward+ renderer
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.012
	env.volumetric_fog_albedo = Color(0.85, 0.9, 1.0)
	env.volumetric_fog_length = 150.0
	env.volumetric_fog_sky_affect = 0.2
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = false
	env.tonemap_exposure = 0.82
	env.fog_enabled = true
	env.fog_density = 0.0025
	env.fog_light_color = Color(0.55, 0.68, 0.8)
	env.fog_sky_affect = 0.0
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.08
	env.adjustment_saturation = 1.12
	sun.rotation_degrees = Vector3(-34, 40, 0)
	sun.light_color = Color(1.0, 0.92, 0.8)
	sun.light_volumetric_fog_energy = 2.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

func _clouds() -> ShaderMaterial:
	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	var n := FastNoiseLite.new()
	n.frequency = 0.008
	tex.noise = n
	var m := _shader("""
shader_type sky;
uniform sampler2D clouds : repeat_enable;
uniform float day = 1.0;
uniform float storm = 0.0;
void sky() {
	vec3 col = mix(vec3(0.7, 0.82, 0.92), vec3(0.2, 0.45, 0.85), clamp(EYEDIR.y * 2.0, 0.0, 1.0));
	if (EYEDIR.y > 0.0) {
		vec2 uv = EYEDIR.xz / (EYEDIR.y + 0.15) * 0.25 + TIME * vec2(0.006, 0.002);
		float c = texture(clouds, uv).r * 0.7 + texture(clouds, uv * 3.0).r * 0.3;
		col = mix(col, vec3(1.0), smoothstep(0.48, 0.72, c) * smoothstep(0.0, 0.15, EYEDIR.y));
	}
	col = mix(col, vec3(dot(col, vec3(0.33))) * 0.6, storm);
	col = mix(col * vec3(0.03, 0.04, 0.09), col, day);
	if (LIGHT0_ENABLED && dot(EYEDIR, LIGHT0_DIRECTION) > 0.9995) {
		col = mix(vec3(0.9, 0.95, 1.1), vec3(4.0, 3.5, 2.5), day) * (1.0 - storm * 0.9);
	}
	COLOR = col;
}
""")
	m.set_shader_parameter("clouds", tex)
	return m

var birds: Array[Node3D] = []
var clock := 0.0

func _birds() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in [-1.0, 1.0]:
		st.add_vertex(Vector3(0, 0, -0.3))
		st.add_vertex(Vector3(side * 1.4, 0, 0.2))
		st.add_vertex(Vector3(0, 0, 0.3))
	st.generate_normals()
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	for i in 12:
		var bird := MeshInstance3D.new()
		bird.mesh = mesh
		bird.material_override = mat
		add_child(bird)
		birds.append(bird)

var fish: Array[Node3D] = []
var homes: Array[Vector3] = []

func _fish() -> void:
	var body := SphereMesh.new()
	body.radius = 0.25
	body.height = 0.5
	body.radial_segments = 6
	body.rings = 2
	var tail := PrismMesh.new()
	tail.size = Vector3(0.4, 0.35, 0.05)
	var colors := [Color.ORANGE, Color.YELLOW, Color.TOMATO, Color.SILVER]
	for i in 150:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = colors[i % colors.size()]
		var f := Node3D.new()
		var b := MeshInstance3D.new()
		b.mesh = body
		b.material_override = mat
		b.scale = Vector3(0.6, 1.0, 2.0)
		f.add_child(b)
		var t := MeshInstance3D.new()
		t.mesh = tail
		t.material_override = mat
		t.position.z = 0.65
		t.basis = Basis(Vector3(0, 1, 0), Vector3(0, 0, -1), Vector3(-1, 0, 0))
		f.add_child(t)
		var x := rng.randf_range(-100.0, 100.0)
		var z := rng.randf_range(35.0, 120.0)
		homes.append(Vector3(x, maxf(height_at(x, z) + 1.0, rng.randf_range(-2.0, -0.7)), z))
		f.scale = Vector3.ONE * rng.randf_range(1.2, 2.0)
		add_child(f)
		fish.append(f)

var butterflies: Array[Node3D] = []
var perches: Array = []

func _butterflies() -> void:
	var colors := [Color(1.0, 0.55, 0.05), Color(0.2, 0.55, 1.0), Color(1.0, 0.9, 0.2), Color.WHITE]
	perches = _spots(120, 2.0)
	for i in perches.size():
		var st := _begin()
		for side in [-1.0, 1.0]:
			for v in [Vector3.ZERO, Vector3(side * 0.22, 0, -0.14), Vector3(side * 0.16, 0, 0.14)]:
				st.add_vertex(v)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = colors[i % colors.size()]
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		var fly := MeshInstance3D.new()
		fly.mesh = _finish(st)
		fly.material_override = mat
		add_child(fly)
		butterflies.append(fly)

func _process(delta: float) -> void:
	clock += delta
	_survival(delta)
	for i in butterflies.size():
		var a := clock * 0.9 + i
		var base: Vector3 = perches[i].origin
		butterflies[i].position = base + Vector3(cos(a) * 1.5, 1.4 + sin(a * 3.0) * 0.4, sin(a * 1.3) * 1.5)
		butterflies[i].rotation.y = -a
		butterflies[i].scale.x = 0.25 + 0.75 * absf(sin(clock * 14.0 + i))
	for i in fish.size():
		var a := clock * 0.6 + i
		fish[i].position = homes[i] + Vector3(cos(a) * 5.0, sin(a * 2.0) * 0.2, sin(a) * 5.0)
		fish[i].rotation.y = PI - a + sin(clock * 10.0 + i) * 0.15
	for i in birds.size():
		var a := clock * 0.2 + i * 0.5
		var r := 40.0 + i * 3.0
		birds[i].position = Vector3(cos(a) * r, 25.0 + sin(a * 3.0 + i) * 2.0, sin(a) * r + 20.0)
		birds[i].rotation.y = PI - a
		birds[i].scale.x = 0.75 + 0.25 * sin(clock * 6.0 + i)   # wing flap

func _player() -> void:
	player = CharacterBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = CapsuleShape3D.new()
	player.add_child(col)
	cam = Camera3D.new()
	cam.position.y = 0.7
	player.add_child(cam)
	player.position = Vector3(0, height_at(0, -10) + 3.0, -10)
	add_child(player)
	cam.make_current()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		player.rotate_y(-e.relative.x * 0.003)
		cam.rotation.x = clampf(cam.rotation.x - e.relative.y * 0.003, -1.4, 1.4)
	elif e is InputEventKey and e.pressed and e.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif e is InputEventMouseButton and e.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _physics_process(delta: float) -> void:
	var input := Vector3(
		float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
		0,
		float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	var speed := 14.0 if Input.is_physical_key_pressed(KEY_SHIFT) else 7.0
	var dir := player.basis * input.normalized() * speed
	player.velocity.x = dir.x
	player.velocity.z = dir.z
	var jump := Input.is_physical_key_pressed(KEY_SPACE)
	if player.position.y < -0.5:        # swimming
		player.velocity.y = 3.0 if jump else move_toward(player.velocity.y, 0.5, 10.0 * delta)
	elif player.is_on_floor():
		player.velocity.y = 7.0 if jump else 0.0
	else:
		player.velocity.y -= 18.0 * delta
	player.move_and_slide()
	player.position.x = clampf(player.position.x, -SIZE / 2 + 2, SIZE / 2 - 2)
	player.position.z = clampf(player.position.z, -SIZE / 2 + 2, SIZE / 2 - 2)

# ---------- survival: fish, wood, fire, food, weather, day and night ----------
const DAY_SECONDS := 300.0

var sun: DirectionalLight3D
var env: Environment
var trunks: Array = []
var fires: Array[Node3D] = []
var hunger := 100.0
var health := 100.0
var wood := 0
var raw := 0
var cooked := 0
var cooking := 0.0
var hour := 9.0
var storm := 0.0
var raining := false
var weather_left := 60.0
var used_trees := {}
var rain: CPUParticles3D
var label: Label
var note := "Catch fish to stay alive"

func _hud() -> void:
	var layer := CanvasLayer.new()
	label = Label.new()
	label.position = Vector2(16, 12)
	label.add_theme_font_size_override("font_size", 20)
	label.add_theme_constant_override("outline_size", 6)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	layer.add_child(label)
	add_child(layer)
	rain = CPUParticles3D.new()
	var drop := BoxMesh.new()
	drop.size = Vector3(0.015, 0.5, 0.015)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.7, 0.8, 1.0, 0.6)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	drop.material = mat
	rain.mesh = drop
	rain.amount = 2500
	rain.lifetime = 0.8
	rain.local_coords = false
	rain.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	rain.emission_box_extents = Vector3(18, 1, 18)
	rain.direction = Vector3.DOWN
	rain.spread = 2.0
	rain.initial_velocity_min = 18.0
	rain.initial_velocity_max = 24.0
	rain.emitting = false
	add_child(rain)

func _survival(delta: float) -> void:
	# day and night
	hour = fmod(hour + delta * 24.0 / DAY_SECONDS, 24.0)
	var height := sin((hour - 6.0) / 24.0 * TAU)       # sun height, -1 to 1
	var day := smoothstep(-0.15, 0.25, height)
	sun.rotation_degrees = Vector3(-maxf(absf(height) * 65.0, 8.0), 40.0 + hour * 8.0, 0)
	# weather
	weather_left -= delta
	if weather_left <= 0.0:
		raining = not raining
		weather_left = rng.randf_range(30.0, 50.0) if raining else rng.randf_range(60.0, 140.0)
		note = "It started to rain" if raining else "The rain stopped"
	storm = move_toward(storm, 1.0 if raining else 0.0, delta * 0.25)
	rain.emitting = raining
	rain.position = player.position + Vector3.UP * 12.0
	sun.light_energy = lerpf(0.18, 1.0, day) * (1.0 - storm * 0.6)
	sun.light_color = Color(0.45, 0.55, 0.9).lerp(Color(1.0, 0.92, 0.8), day)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.fog_light_color = Color(0.03, 0.05, 0.1).lerp(Color(0.55, 0.68, 0.8), day * (1.0 - storm * 0.5))
	env.fog_density = 0.0025 + storm * 0.008
	var sky_mat := env.sky.sky_material as ShaderMaterial
	sky_mat.set_shader_parameter("day", day)
	sky_mat.set_shader_parameter("storm", storm)
	# hunger and health
	hunger = maxf(hunger - delta * 0.5, 0.0)
	health = clampf(health + (-2.0 if hunger <= 0.0 else 1.0) * delta, 0.0, 100.0)
	if health <= 0.0:
		player.position = Vector3(0, height_at(0, -10) + 3.0, -10)
		hunger = 100.0
		health = 100.0
		raw = 0
		cooked = 0
		note = "You starved. Try again"
	# fires burn down, faster in rain
	for f in fires.duplicate():
		var left: float = f.get_meta("fuel") - delta * (6.0 if raining else 1.0)
		f.set_meta("fuel", left)
		(f.get_node("Light") as OmniLight3D).light_energy = 2.5 + sin(clock * 17.0) * 0.4 + sin(clock * 7.0) * 0.3
		_flicker(f)
		(f.get_node("campfire-fishing-stand") as Node3D).visible = cooking > 0.0 and f.position.distance_to(player.position) < 4.0
		if left <= 0.0:
			fires.erase(f)
			f.queue_free()
			note = "A fire went out"
	if cooking > 0.0:
		if _near_fire():
			cooking -= delta
			if cooking <= 0.0:
				cooked += 1
				note = "Fish is fried. Press R to eat"
		else:
			cooking = 0.0
			raw += 1
			note = "You left the fire"
	label.text = "Health %d   Food %d   Wood %d   Raw fish %d   Fried fish %d   %02d:00\nE catch fish / chop wood   F make fire (3 wood)   Q fry fish   R eat\n%s" % [health, hunger, wood, raw, cooked, int(hour), note]

# a pointed, faceted flame: each face gets its own shade
func _flame(height: float, width: float, col: Color) -> ArrayMesh:
	var st := _begin()
	var ring: Array[Vector3] = []
	for i in 5:
		var a := i * TAU / 5.0
		ring.append(Vector3(cos(a) * width, height * 0.28, sin(a) * width))
	var tip := Vector3(width * 0.35, height, 0)
	for i in 5:
		var a := ring[i]
		var b := ring[(i + 1) % 5]
		var shade := 0.07 * (i % 3)
		st.set_color(col.lightened(shade))
		for v in [a, tip, b]:
			st.add_vertex(v)
		st.set_color(col.darkened(shade))
		for v in [a, b, Vector3.ZERO]:
			st.add_vertex(v)
	return _finish(st)

func _flicker(fire: Node3D) -> void:
	var flames := fire.get_node("Flames")
	for i in flames.get_child_count():
		var part := flames.get_child(i) as Node3D
		if i < 6:
			var t := snappedf(clock, 0.08)   # stepped, choppy movement
			var size: float = part.get_meta("size")
			part.scale = Vector3(size, size * (1.0 + sin(t * 11.0 + i * 2.3) * 0.22 + sin(t * 23.0 + i) * 0.1), size)
			part.rotation = Vector3(sin(t * 7.0 + i) * 0.1, i * 1.3 + sin(t * 5.0 + i) * 0.5, sin(t * 9.0 + i * 3.0) * 0.1)
		else:
			var u := fmod(clock * 0.7 + i * 0.13, 1.0)
			part.position = Vector3(sin(i * 2.4 + u * 4.0) * 0.35, 0.5 + u * 1.8, cos(i * 1.7 + u * 3.0) * 0.35)
			part.scale = Vector3.ONE * (1.0 - u)

func _near_fire() -> bool:
	for f in fires:
		if f.position.distance_to(player.position) < 4.0:
			return true
	return false

func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func _input(e: InputEvent) -> void:
	if not (e is InputEventKey and e.pressed and not e.echo):
		return
	match e.physical_keycode:
		KEY_E:
			_grab()
		KEY_F:
			_make_fire()
		KEY_Q:
			if cooking > 0.0:
				note = "Already frying"
			elif raw > 0 and _near_fire():
				raw -= 1
				cooking = 4.0
				note = "Frying..."
			else:
				note = "You need a raw fish and a fire close by"
		KEY_R:
			if cooked > 0:
				cooked -= 1
				hunger = minf(hunger + 35.0, 100.0)
				note = "Tasty"
			else:
				note = "No fried fish"

func _grab() -> void:
	for f in fish:
		if f.visible and _flat_distance(f.position, player.position) < 4.0:
			f.visible = false
			raw += 1
			note = "You caught a fish"
			get_tree().create_timer(60.0).timeout.connect(f.show)
			return
	for t in trunks:
		if not used_trees.has(t) and _flat_distance(t, player.position) < 2.5:
			used_trees[t] = true
			wood += 2
			note = "You collected wood"
			return
	note = "Nothing here. Swim to a fish or walk up to a tree"

func _make_fire() -> void:
	var spot := player.position - player.basis.z * 2.0
	var ground := height_at(spot.x, spot.z)
	if wood < 3:
		note = "You need 3 wood"
		return
	if ground < 0.3:
		note = "You cannot make a fire in water"
		return
	wood -= 3
	var fire := Node3D.new()
	fire.position = Vector3(spot.x, ground, spot.z)
	# Kenney campfire models (CC0), in res://assets/fire
	for part in ["campfire_stones", "campfire_logs", "campfire-fishing-stand"]:
		var model: Node3D = load("res://assets/fire/%s.glb" % part).instantiate()
		model.name = part
		model.scale = Vector3.ONE * 3.5
		fire.add_child(model)
	fire.get_node("campfire-fishing-stand").visible = false
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.vertex_color_use_as_albedo = true
	glow.vertex_color_is_srgb = true
	glow.albedo_color = Color(1.0, 0.72, 0.55)   # deeper orange
	var flames := Node3D.new()
	flames.name = "Flames"
	# x, z, height, width, colour
	for d in [[0.0, 0.0, 1.3, 0.34, Color(0.95, 0.3, 0.04)],
			[0.27, 0.1, 0.8, 0.22, Color(0.85, 0.16, 0.03)],
			[-0.24, 0.17, 0.9, 0.22, Color(1.0, 0.45, 0.05)],
			[-0.05, -0.27, 0.7, 0.2, Color(0.9, 0.22, 0.03)],
			[0.08, 0.25, 0.75, 0.19, Color(1.0, 0.72, 0.1)],
			[-0.12, -0.05, 0.65, 0.17, Color(1.0, 0.85, 0.25)]]:
		var tongue := MeshInstance3D.new()
		tongue.mesh = load("res://assets/fire/flame.res")   # KayKit flame (CC0)
		tongue.scale = Vector3.ONE * d[2]
		tongue.set_meta("size", d[2])
		tongue.material_override = glow
		tongue.position = Vector3(d[0], 0.15, d[1])
		flames.add_child(tongue)
	for k in 8:     # sparks
		var spark := MeshInstance3D.new()
		spark.mesh = _flame(0.12, 0.04, Color(1.0, 0.7, 0.15))
		spark.material_override = glow
		flames.add_child(spark)
	fire.add_child(flames)
	var light := OmniLight3D.new()
	light.name = "Light"
	light.position.y = 1.0
	light.light_color = Color(1.0, 0.55, 0.2)
	light.omni_range = 14.0
	fire.add_child(light)
	fire.set_meta("fuel", 90.0)
	add_child(fire)
	fires.append(fire)
	note = "Fire is burning. Press Q to fry a fish"

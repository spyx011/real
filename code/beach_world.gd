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
	_player()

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
	grass = mix(grass, vec3(0.42, 0.31, 0.19), smoothstep(0.55, 0.72, big));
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
	var plane := PlaneMesh.new()
	plane.size = Vector2(800, 800)
	plane.subdivide_width = 200
	plane.subdivide_depth = 200
	var mi := MeshInstance3D.new()
	mi.mesh = plane
	mi.material_override = _shader("""
shader_type spatial;
render_mode cull_disabled;
void vertex() {
	VERTEX.y += sin(VERTEX.z * 0.25 + TIME * 1.6) * 0.3
		+ sin(VERTEX.x * 0.18 + TIME * 1.1) * 0.2;
}
void fragment() {
	NORMAL = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	ALBEDO = vec3(0.05, 0.45, 0.6);
	ALPHA = 0.6;
	ROUGHNESS = 0.15;
}
""")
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

func _oak() -> ArrayMesh:
	var st := _begin()
	var bark := Color(0.36, 0.27, 0.2)
	var fork := Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(2.0, 3.0), rng.randf_range(-0.3, 0.3))
	_limb(st, Vector3.ZERO, fork, 0.45, 0.28, bark)
	var leaf := Color(0.27, 0.42, 0.17)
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
	for i in 6:        # curved trunk
		var xf := Transform3D(Basis(Vector3.BACK, -0.05 * i), Vector3(0.035 * i * i, 0.5 + i, 0))
		_add(st, _cyl(0.3 - i * 0.02, 0.24 - i * 0.02, 1.15), xf, Color(0.55, 0.4, 0.24))
	var crown := Vector3(1.0, 6.2, 0)
	for i in 8:        # drooping leaves
		var turn := Basis(Vector3.UP, i * TAU / 8.0)
		var from := crown
		for j in 3:
			var b := turn * Basis(Vector3.BACK, 0.35 - j * 0.5)
			var to := from + b.x * 1.2
			_limb(st, from, to, 0.05, 0.03, Color(0.35, 0.45, 0.15))
			for k in 6:      # leaflets on both sides of the frond
				var at := from.lerp(to, k / 6.0)
				for side in [-1.0, 1.0]:
					var blade := turn * Basis(Vector3.UP, side * 1.0 + PI / 2.0) * Basis(Vector3.RIGHT, 0.45)
					_leaf(st, Transform3D(blade, at), Color(0.22, 0.52, 0.17).lightened(rng.randf() * 0.12), 0.95 - j * 0.2, 0.16)
			from = to
	_add(st, _ball(0.3), _at(1.0, 5.9, 0.25), Color(0.4, 0.26, 0.12))
	_add(st, _ball(0.3), _at(0.8, 5.9, -0.2), Color(0.4, 0.26, 0.12))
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
	for i in 2:
		kinds.append([_palm(), _spots(35, 0.4, 1.5)])
	for kind in kinds:
		_scatter(kind[0], mat, kind[1])
		for t in kind[1]:
			var shape := CylinderShape3D.new()
			shape.radius = 0.4
			shape.height = 4.0
			_solid(shape, t.origin + Vector3.UP * 2.0)

func _rock() -> ArrayMesh:
	var st := _begin()
	var squash := Transform3D(Basis().scaled(Vector3(1.3, 0.8, 1.0)), Vector3(0, 0.4, 0))
	_add(st, _ball(1.0), squash, Color(0.5, 0.5, 0.52), 0.8)
	_add(st, _ball(0.55), _at(1.2, 0.2, 0.4), Color(0.42, 0.42, 0.45), 0.8)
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
	var litter := _begin()
	var autumn := [Color(0.6, 0.38, 0.12), Color(0.45, 0.28, 0.12), Color(0.66, 0.55, 0.16)]
	for i in 14:
		var at := Vector3(rng.randf_range(-1.2, 1.2), rng.randf_range(0.02, 0.1), rng.randf_range(-1.2, 1.2))
		_leaf(litter, Transform3D(_any_turn(0.15), at), autumn[i % 3], 0.3, 0.18)
	for item in [[_finish(tuft), _spots(7000, 1.9)], [_finish(litter), _spots(1200, 1.9)]]:
		var list: Array = item[1]
		for i in list.size():
			var t: Transform3D = list[i]
			t.origin.y += 0.32
			list[i] = t
		_scatter(item[0], mat, list).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _sky() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, 35, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var env := Environment.new()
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
	env.glow_enabled = true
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
void sky() {
	vec3 col = mix(vec3(0.7, 0.82, 0.92), vec3(0.2, 0.45, 0.85), clamp(EYEDIR.y * 2.0, 0.0, 1.0));
	if (EYEDIR.y > 0.0) {
		vec2 uv = EYEDIR.xz / (EYEDIR.y + 0.15) * 0.25 + TIME * vec2(0.006, 0.002);
		float c = texture(clouds, uv).r * 0.7 + texture(clouds, uv * 3.0).r * 0.3;
		col = mix(col, vec3(1.0), smoothstep(0.48, 0.72, c) * smoothstep(0.0, 0.15, EYEDIR.y));
	}
	if (LIGHT0_ENABLED && dot(EYEDIR, LIGHT0_DIRECTION) > 0.9995) {
		col = vec3(4.0, 3.5, 2.5);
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
	for i in 80:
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
		var z := rng.randf_range(60.0, 160.0)
		homes.append(Vector3(x, maxf(height_at(x, z) + 1.0, rng.randf_range(-3.0, -0.8)), z))
		add_child(f)
		fish.append(f)

func _process(delta: float) -> void:
	clock += delta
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

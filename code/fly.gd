extends Node3D
# Attach to the fly MODEL node (the child of your CharacterBody3D).
# Animates the wings (FLYALA) and the six legs (FLYPAT chains).

@export_enum("auto", "idle", "walk", "fly", "fall") var mode := "auto"
@export var flap_angle := 0.8
@export var step_angle := 0.28

var parts: Array = []   # one entry per animated joint
var legs := 0
var fwd := Vector3.FORWARD
var up := Vector3.UP
var right := Vector3.RIGHT
var middle := Vector3.ZERO
var clock := 0.0
var phase := 0.0
var fly_mix := 0.0
var walk_mix := 0.0

func _ready() -> void:
	var eyes := _centre(_points_of("FLYOJO*"))
	var tail := _centre(_points_of("FLYCUL*"))
	var wing_c := _centre(_points_of("FLYALA*"))
	var foot_c := _centre(_points_of("FLYPAT*"))
	middle = _centre(_points_of("FLYCAB*")).lerp(tail, 0.4)
	fwd = (eyes - tail).normalized()
	up = (wing_c - foot_c).slide(fwd).normalized()
	right = fwd.cross(up).normalized()
	for wing in find_children("FLYALA*", "Node3D", true, false):
		var pts := _points(wing)
		var root_point := _nearest(pts, middle + fwd * 1000000.0)   # front end = hinge
		_add(wing, root_point, "wing", _side(_centre(pts)), 0, 0)
		for m in wing.find_children("*", "MeshInstance3D", true, false):
			for i in m.mesh.get_surface_count():     # see-through wings
				var mat = m.get_active_material(i)
				if mat is BaseMaterial3D:
					mat = mat.duplicate()
					mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
					mat.cull_mode = BaseMaterial3D.CULL_DISABLED
					mat.albedo_color.a = 0.55
					m.set_surface_override_material(i, mat)
	var chains := []
	for n in find_children("FLYPAT*", "Node3D", true, false):
		if not String(n.get_parent().name).begins_with("FLYPAT"):
			var chain: Array = [n]
			chain.append_array(n.find_children("FLYPAT*", "Node3D", true, false))
			chains.append(chain)
	# order front to back so the walk alternates like a real insect (tripod gait)
	chains.sort_custom(func(a, b): return _own(a[0]).dot(fwd) > _own(b[0]).dot(fwd))
	var count := {-1.0: 0, 1.0: 0}
	for chain in chains:
		var side := _side(_centre(_points(chain[0])))
		var row: int = count[side]
		count[side] += 1
		var group := (row + (0 if side > 0 else 1)) % 2
		var before := middle
		for i in chain.size():
			var own := _own_points(chain[i])
			if own.is_empty():
				continue
			var joint := _nearest(own, before)
			before = _centre(own)
			if i == 1 or i == 3:
				_add(chain[i], joint, "hip" if i == 1 else "knee", side, row, group)
		legs += 1

func _add(node: Node3D, joint: Vector3, kind: String, side: float, row: int, group: int) -> void:
	var parent_space := _to_model(node.get_parent())
	parts.append({"node": node, "rest": node.transform, "parent": parent_space,
		"joint": joint, "kind": kind, "side": side, "row": row, "group": group})

# transform of a node measured from this model node
func _to_model(n: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	while n != self:
		if n is Node3D:
			t = n.transform * t
		n = n.get_parent()
	return t

func _points(n: Node) -> PackedVector3Array:
	var out := PackedVector3Array()
	var meshes := n.find_children("*", "MeshInstance3D", true, false)
	if n is MeshInstance3D:
		meshes.append(n)
	for m in meshes:
		var t := _to_model(m)
		for v in m.mesh.get_faces():
			out.append(t * v)
	return out

# the mesh of one leg segment only, not the segments after it
func _own_points(n: Node) -> PackedVector3Array:
	var out := PackedVector3Array()
	for c in n.get_children():
		if not String(c.name).begins_with("FLYPAT"):
			out.append_array(_points(c))
	return out

func _own(n: Node) -> Vector3:
	return _centre(_own_points(n))

func _points_of(pattern: String) -> PackedVector3Array:
	var out := PackedVector3Array()
	for n in find_children(pattern, "Node3D", true, false):
		out.append_array(_own_points(n) if pattern == "FLYPAT*" else _points(n))
	return out

func _centre(pts: PackedVector3Array) -> Vector3:
	var sum := Vector3.ZERO
	for p in pts:
		sum += p
	return sum / maxi(pts.size(), 1)

# average of the few points closest to a target: that is where the joint is
func _nearest(pts: PackedVector3Array, target: Vector3) -> Vector3:
	var list := Array(pts)
	list.sort_custom(func(a, b): return a.distance_squared_to(target) < b.distance_squared_to(target))
	return _centre(PackedVector3Array(list.slice(0, maxi(3, list.size() / 25))))

func _side(p: Vector3) -> float:
	return 1.0 if (p - middle).dot(right) > 0.0 else -1.0

func _state() -> String:
	if mode != "auto":
		return mode
	var body := get_parent()
	while body and not body is CharacterBody3D:
		body = body.get_parent()
	if body == null or not "landed" in body:
		return "idle"
	if body.landed:
		var going: Vector3 = body.velocity.slide(body.normal)
		return "walk" if going.length() > body.size * 0.25 else "idle"
	return "fly" if body.flapping else "fall"

func _process(delta: float) -> void:
	clock += delta
	var state := _state()
	fly_mix = move_toward(fly_mix, 1.0 if state == "fly" else 0.0, delta * 8.0)
	walk_mix = move_toward(walk_mix, 1.0 if state == "walk" else 0.0, delta * 6.0)
	phase += delta * 16.0
	# every few seconds an idle fly rubs its front legs together
	var rubbing := state == "idle" and fmod(clock, 6.0) > 3.5
	for p in parts:
		var s: float = p.side
		var lift := 0.0     # + raises the tip
		var sweep := 0.0    # about the up axis
		if p.kind == "wing":
			var beat := sin(clock * 75.0)
			sweep = s * 0.9 * fly_mix
			lift = (beat * flap_angle + 0.25) * fly_mix
			if state == "fall":
				sweep = s * 0.5
				lift = 0.35
		else:
			var t: float = phase + p.group * PI
			if p.kind == "hip":
				sweep = s * sin(t) * step_angle * walk_mix
				lift = maxf(cos(t), 0.0) * step_angle * walk_mix
				sweep -= s * 0.35 * fly_mix           # trail the legs in flight
				lift -= 0.15 * fly_mix
				if rubbing and p.row == 0:
					sweep = s * (0.3 + sin(clock * 14.0 + s * 1.6) * 0.12)
					lift = 0.2 + sin(clock * 14.0 + s * 1.6) * 0.08
				if state == "fall":
					lift = 0.25 + sin(clock * 9.0 + p.row) * 0.08
			else:
				lift = -maxf(cos(t), 0.0) * step_angle * walk_mix
				lift -= 0.45 * fly_mix                # fold the knees
				if rubbing and p.row == 0:
					lift = -0.2
		var turn := Basis(up, sweep) * Basis(fwd, -s * lift)
		var about := Transform3D(Basis(), p.joint) * Transform3D(turn, Vector3.ZERO) * Transform3D(Basis(), -p.joint)
		var space: Transform3D = p.parent
		p.node.transform = space.affine_inverse() * about * space * p.rest

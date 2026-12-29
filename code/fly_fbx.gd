extends CharacterBody3D
# Attach to the CharacterBody3D that has your fly model as a child.

@export var model_yaw := 90.0     # turns the model so its head faces forward
@export var speed := 6.0          # in body lengths per second
@export var dash := 13.0
@export var twitch := 0.0         # random darting: 0 = steady, 1 = jumpy
@export var wing_swing := 0.5
@export var gravity := 9.8        # metres per second squared, like real life
@export var fall_limit := 8.0     # air drag stops it falling any faster

var model := Node3D.new()
var wings: Array = []
var rest: Array = []
var size := 1.0                   # body length, measured from your model
var arm := SpringArm3D.new()
var pivot := Node3D.new()
var yaw := 0.0
var pitch := -0.25
var landed := false
var normal := Vector3.UP
var clock := 0.0
var jerk := Vector3.ZERO
var next_jerk := 0.0
var no_land := 0.0
var flapping := true
var heading := Vector3.FORWARD

func _ready() -> void:
	var parts := []
	for c in get_children():
		if c is Camera3D:
			c.current = false
		elif c is Node3D and not c is CollisionShape3D and not c is SpringArm3D:
			parts.append(c)
	add_child(model)
	for p in parts:
		p.reparent(model)
	model.rotation_degrees.y = model_yaw
	# keep your scale: turning the body would otherwise reset it to 1
	var keep := scale
	scale = Vector3.ONE
	model.basis = Basis.from_scale(keep) * model.basis
	for c in get_children():
		if c is CollisionShape3D:
			c.position *= keep
			c.scale *= keep
	var box := AABB()
	var first := true
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = global_transform.affine_inverse() * m.global_transform * m.get_aabb()
		box = b if first else box.merge(b)
		first = false
	if not first:
		size = maxf(box.size.z, 0.05)
	if find_children("*", "CollisionShape3D", false, false).is_empty():
		var col := CollisionShape3D.new()
		var ball := SphereShape3D.new()
		ball.radius = size * 0.3
		col.shape = ball
		add_child(col)
	wings = model.find_children("*ing*", "Node3D", true, false)
	for w in wings:
		rest.append(w.transform)
	for a in model.find_children("*", "AnimationPlayer", true, false):
		var names: PackedStringArray = a.get_animation_list()
		if names.size() > 0:
			a.get_animation(names[0]).loop_mode = Animation.LOOP_LINEAR
			a.play(names[0], -1, 3.0)
	safe_margin = clampf(size * 0.01, 0.001, 0.02)
	arm.margin = size * 0.05
	pivot.top_level = true
	add_child(pivot)
	arm.spring_length = size * 2.5
	arm.add_excluded_object(get_rid())
	pivot.add_child(arm)
	var cam := Camera3D.new()
	cam.near = size * 0.05
	arm.add_child(cam)
	cam.make_current()
	pivot.global_position = global_position
	yaw = rotation.y
	rotation = Vector3.ZERO
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= e.relative.x * 0.003
		pitch = clampf(pitch - e.relative.y * 0.003, -1.3, 1.0)
	elif e is InputEventMouseButton and e.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif e is InputEventKey and e.pressed and not e.echo:
		match e.physical_keycode:
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			KEY_Q:            # flies turn in sudden snaps
				yaw += PI / 2.0
			KEY_E:
				yaw -= PI / 2.0

func _axis(positive: Key, negative: Key) -> float:
	return float(Input.is_physical_key_pressed(positive)) - float(Input.is_physical_key_pressed(negative))

func _physics_process(delta: float) -> void:
	clock += delta
	no_land -= delta
	var turn := Basis(Vector3.UP, yaw)
	var input := Vector3(_axis(KEY_D, KEY_A), 0, _axis(KEY_S, KEY_W))
	var lift := _axis(KEY_SPACE, KEY_CTRL)

	if landed and Input.is_physical_key_pressed(KEY_SPACE):
		landed = false           # real flies jump before they fly
		no_land = 0.4
		velocity = (normal + turn.z * 0.4) * speed * size

	var up := normal if landed else Vector3.UP
	var forward := (-turn.z).slide(up)
	if forward.length() < 0.1:
		forward = Vector3.UP.slide(up)
	forward = forward.normalized()

	if landed:                   # crawl on floors, walls and ceilings
		var walk := (forward.cross(up) * input.x - forward * input.z).limit_length(1.0)
		velocity = walk * speed * 0.3 * size - normal * size
	else:
		next_jerk -= delta       # little random darts
		if next_jerk <= 0.0:
			next_jerk = randf_range(0.08, 0.35)
			jerk = Vector3(randf_range(-1, 1), randf_range(-0.6, 0.6), randf_range(-1, 1)) * twitch
		var top := dash if Input.is_physical_key_pressed(KEY_SHIFT) else speed
		var wanted := (turn * input).limit_length(1.0) * top
		# no keys (or Ctrl) stops the wings, so it falls
		flapping = lift >= 0.0 and (input != Vector3.ZERO or lift > 0.0 or no_land > 0.0)
		var k := 1.0 - exp(-9.0 * delta)
		if flapping:
			velocity = velocity.lerp((wanted + Vector3.UP * lift * top + jerk * 1.2) * size, k)
		else:
			var fall := maxf(velocity.y - gravity * delta, -fall_limit)
			velocity = velocity.lerp(Vector3.ZERO, 1.0 - exp(-1.0 * delta))
			velocity.y = fall

	up_direction = up
	move_and_slide()

	if get_slide_collision_count() > 0:
		if no_land <= 0.0:
			normal = get_slide_collision(0).get_normal()
			landed = true
	elif landed and not test_move(global_transform, -normal * size * 0.15):
		landed = false           # only take off when the surface is really gone

	# the head always points where the fly is going
	var flat := Vector3(velocity.x, 0, velocity.z)
	if flat.length() > size * 1.5:
		heading = flat.normalized()
	var goal: Basis
	if landed:
		var going := velocity.slide(up)
		if going.length() > size * 0.3:
			heading = going.normalized()
		var face := heading.slide(up)
		goal = Basis.looking_at(face if face.length() > 0.1 else forward, up)
	else:
		var climb := clampf(velocity.y / (speed * size), -1.0, 1.0)
		var bank := clampf(basis.z.signed_angle_to(-heading, Vector3.UP), -0.6, 0.6)
		goal = Basis.looking_at(heading, Vector3.UP) * Basis.from_euler(Vector3(0.25 + climb * 0.4, 0, bank))
	basis = basis.orthonormalized().slerp(goal.orthonormalized(), 1.0 - exp(-14.0 * delta))

	for i in wings.size():
		var flap := 0.0 if landed or not flapping else sin(clock * 90.0) * wing_swing
		var flip := -1.0 if i % 2 == 1 else 1.0
		var r: Transform3D = rest[i]
		var axis := Basis(Vector3.UP, -deg_to_rad(model_yaw)) * Vector3.BACK
		wings[i].transform = Transform3D(Basis(axis, flap * flip) * r.basis, r.origin)

	_follow(delta)

# the camera moves in the same step as the fly, so they cannot drift apart
func _follow(delta: float) -> void:
	pivot.global_position = pivot.global_position.lerp(global_position + Vector3.UP * size * 0.4, 1.0 - exp(-15.0 * delta))
	pivot.rotation = Vector3(pitch, yaw, 0)

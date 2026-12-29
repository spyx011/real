extends Camera3D

@export var distance := 9.0
@export var height := 3.0
@export var smooth := 5.0

@onready var plane: Node3D = get_parent()

func _ready() -> void:
	top_level = true      # move on our own, not glued to the plane
	current = true
	global_position = _target()
	look_at(plane.global_position)

func _target() -> Vector3:
	var back := plane.global_basis.z     # the nose points to -Z
	return plane.global_position + back * distance + Vector3.UP * height

func _physics_process(delta: float) -> void:
	var t := 1.0 - exp(-smooth * delta)
	global_position = global_position.lerp(_target(), t)
	look_at(plane.global_position - plane.global_basis.z * 5.0, Vector3.UP)

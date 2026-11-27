extends RayCast3D

@export var oppSide: int

func _ready():
	add_exception(owner)

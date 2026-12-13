extends Control

## Folder containing 00.png, 1N.png, 2E.png, LN.png, ... (see DungeonGenerator.ROOM_NAMES)
@export_dir var room_image_dir := "res://Dungeon/rooms"
@export var cell_size := 32
@export var default_size := 8
@export var max_size := 32
@export var initial_blank_rooms := 3
@export var pixel_art := true

var _generator := DungeonGenerator.new()
var _textures: Dictionary[String, Texture2D] = {}
var _map_container: Node
var _size_spin: SpinBox
var _status: Label


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	if pixel_art:
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_load_textures()
	_build_ui()
	_on_generate_pressed()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and _map_container != null:
		_recenter_tiles()


func _load_textures() -> void:
	_textures.clear()
	for room_name in DungeonGenerator.ROOM_NAMES:
		var path := room_image_dir.path_join(room_name + ".png")
		if ResourceLoader.exists(path):
			var res := load(path)
			if res is Texture2D:
				_textures[room_name] = res
			else:
				push_warning("File is not a Texture2D: " + path)
		else:
			push_warning("Missing or unimported room image: " + path)


func _build_ui() -> void:
	var bar := HBoxContainer.new()
	bar.position = Vector2(12, 12)
	add_child(bar)

	var label := Label.new()
	label.text = "Size (n):"
	bar.add_child(label)

	_size_spin = SpinBox.new()
	_size_spin.min_value = 1
	_size_spin.max_value = max_size
	_size_spin.step = 1
	_size_spin.value = default_size
	bar.add_child(_size_spin)

	var button := Button.new()
	button.text = "Generate"
	button.pressed.connect(_on_generate_pressed)
	bar.add_child(button)

	_status = Label.new()
	bar.add_child(_status)

	# Basic Node holding the generated tile nodes directly
	_map_container = Node.new()
	_map_container.name = "DungeonMapNode"
	add_child(_map_container)


func _on_generate_pressed() -> void:
	var n := int(_size_spin.value)
	var start := Time.get_ticks_msec()
	var dungeon := _generator.generate(n, 200, 4, initial_blank_rooms)
	if dungeon.is_empty():
		_status.text = "  Could not collapse a dungeon, try again."
		return
	_display(n, dungeon)
	_status.text = "  Generated %dx%d in %d ms" % [n, n, Time.get_ticks_msec() - start]


@warning_ignore("integer_division")
func _display(n: int, dungeon: PackedInt32Array) -> void:
	for child in _map_container.get_children():
		child.queue_free()

	var px := float(maxi(cell_size, 8))
	var grid_px := Vector2(n * px, n * px)
	var origin := (get_viewport_rect().size - grid_px) * 0.5

	for i in n * n:
		var r := i / n
		var c := i % n
		var name := DungeonGenerator.room_name(dungeon[i])
		var tile := _make_tile(name, px)
		tile.set_meta("grid_rc", Vector2i(r, c))
		tile.set_meta("cell_px", px)
		tile.set_meta("grid_px", grid_px)
		tile.position = origin + Vector2(c * px, r * px)
		_map_container.add_child(tile)


@warning_ignore("integer_division")
func _recenter_tiles() -> void:
	var children := _map_container.get_children()
	if children.is_empty():
		return
	var first := children[0]
	if not first.has_meta("grid_px"):
		return
	var grid_px: Vector2 = first.get_meta("grid_px")
	var origin := (get_viewport_rect().size - grid_px) * 0.5
	for child in children:
		if child is Node2D and child.has_meta("grid_rc") and child.has_meta("cell_px"):
			var rc: Vector2i = child.get_meta("grid_rc")
			var px: float = child.get_meta("cell_px")
			child.position = origin + Vector2(rc.y * px, rc.x * px)


func _make_tile(room_name: String, px: float) -> Node2D:
	var holder := Node2D.new()
	var tex: Texture2D = _textures.get(room_name)
	if tex != null:
		var sprite := Sprite2D.new()
		sprite.texture = tex
		sprite.centered = false
		var tex_size := tex.get_size()
		if tex_size.x > 0.0 and tex_size.y > 0.0:
			sprite.scale = Vector2(px / tex_size.x, px / tex_size.y)
		holder.add_child(sprite)
	return holder

class_name DungeonGenerator
extends RefCounted
## Wave Function Collapse dungeon generator.
## A room id is its door bitmask (N=1, E=2, S=4, W=8). Cells are stored flat: index = row * n + col.

const NORTH := 1
const EAST := 2
const SOUTH := 4
const WEST := 8
const ALL_ROOMS := 0xFFFF  # a "domain": bit i set => room id i is still possible
const BLANK_ROOM := 0
const BLANK_DOMAIN := 1 << BLANK_ROOM

const DIR_BITS := [NORTH, EAST, SOUTH, WEST]
const OPP_DIR := [2, 3, 0, 1]
const OPP_BITS := [SOUTH, WEST, NORTH, EAST]
const DR := [-1, 0, 1, 0]
const DC := [0, 1, 0, -1]
const WALL_BITS := [NORTH, SOUTH, WEST, EAST]  # top, bottom, left, right

## Indexed by door bitmask. These are also the image file names (res://rooms/<name>.png).
const ROOM_NAMES: Array[String] = [
	"00", "1N", "1E", "2N", "1S", "LN", "2E", "3N",
	"1W", "2W", "LE", "3W", "2S", "3S", "3E", "4N",
]

var rng := RandomNumberGenerator.new()

var _has_door := PackedInt32Array()  # per direction: set of room ids with a door that way
var _pop := PackedByteArray()        # popcount lookup for 16-bit domains


func _init() -> void:
	rng.randomize()
	_has_door.resize(4)
	for room in 16:
		for d in 4:
			if room & DIR_BITS[d]:
				_has_door[d] |= 1 << room
	_pop.resize(1 << 16)
	for i in range(1, 1 << 16):
		_pop[i] = _pop[i >> 1] + (i & 1)


## Returns a flat n*n array of door masks, or an empty array on failure.
## initial_blank_rooms places blank ("00") tiles first before standard WFC collapsing begins.
func generate(
	n: int,
	max_attempts := 200,
	min_wall_exits := 4,
	initial_blank_rooms := 3
) -> PackedInt32Array:
	for _attempt in max_attempts:
		var dungeon := _run_wfc(n, initial_blank_rooms)
		if dungeon.is_empty():
			continue
		_enforce_wall_exits(n, dungeon, min_wall_exits)
		_connect_to_four_wall_component(n, dungeon)
		return dungeon
	return PackedInt32Array()


static func room_name(mask: int) -> String:
	return ROOM_NAMES[mask]


# ---------------------------------------------------------------- WFC

func _run_wfc(n: int, initial_blank_rooms: int) -> PackedInt32Array:
	var grid := PackedInt32Array()
	grid.resize(n * n)
	grid.fill(ALL_ROOMS)

	# No doors leading off the map
	for i in n:
		grid[i] &= ~_has_door[0]
		grid[(n - 1) * n + i] &= ~_has_door[2]
		grid[i * n] &= ~_has_door[3]
		grid[i * n + n - 1] &= ~_has_door[1]

	var all_cells: Array = range(n * n)
	if not _propagate(n, grid, all_cells):
		return PackedInt32Array()

	# Phase 1: place blank rooms first until the target count is reached or no valid spot remains
	var target_blanks := mini(maxi(initial_blank_rooms, 0), n * n)
	var placed_blanks := 0
	while placed_blanks < target_blanks:
		var candidates: Array[int] = []
		for i in n * n:
			if grid[i] != BLANK_DOMAIN and (grid[i] & BLANK_DOMAIN) != 0:
				candidates.append(i)
		if candidates.is_empty():
			break
		var pick: int = candidates[rng.randi() % candidates.size()]
		grid[pick] = BLANK_DOMAIN
		placed_blanks += 1
		if not _propagate(n, grid, [pick]):
			return PackedInt32Array()

	# Phase 2: collapse remaining cells using standard WFC
	while true:
		var best := -1
		var best_count := 17
		for i in n * n:
			var cnt := _pop[grid[i]]
			if cnt > 1 and cnt < best_count:
				best = i
				best_count = cnt
		if best == -1:
			break
		grid[best] = 1 << _random_room_from(grid[best])
		if not _propagate(n, grid, [best]):
			return PackedInt32Array()

	var result := PackedInt32Array()
	result.resize(n * n)
	for i in n * n:
		for room in 16:
			if grid[i] == 1 << room:
				result[i] = room
	return result


func _random_room_from(domain: int) -> int:
	var options: Array[int] = []
	for room in 16:
		if domain & (1 << room):
			options.append(room)
	return options[rng.randi() % options.size()]


@warning_ignore("integer_division")
func _propagate(n: int, grid: PackedInt32Array, queue: Array) -> bool:
	var head := 0
	while head < queue.size():
		var idx: int = queue[head]
		head += 1
		var r := idx / n
		var c := idx % n
		var domain := grid[idx]

		for d in 4:
			var nr: int = r + DR[d]
			var nc: int = c + DC[d]
			if nr < 0 or nr >= n or nc < 0 or nc >= n:
				continue

			var opp: int = _has_door[OPP_DIR[d]]
			var allowed := 0
			if domain & _has_door[d]:
				allowed |= opp                    # we may have a door -> neighbor must
			if domain & ~_has_door[d]:
				allowed |= ALL_ROOMS & ~opp       # we may lack one -> neighbor must lack it

			var nidx := nr * n + nc
			var narrowed := grid[nidx] & allowed
			if narrowed == 0:
				return false
			if narrowed != grid[nidx]:
				grid[nidx] = narrowed
				queue.append(nidx)
	return true


# ---------------------------------------------------------------- Post-processing

func _wall_cell(n: int, wall: int, i: int) -> int:
	match wall:
		0: return i
		1: return (n - 1) * n + i
		2: return i * n
		_: return i * n + n - 1


func _shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


func _enforce_wall_exits(n: int, dungeon: PackedInt32Array, min_exits: int) -> void:
	min_exits = mini(min_exits, n)
	for wall in 4:
		var bit: int = WALL_BITS[wall]
		var exits := 0
		var closed: Array = []
		for i in n:
			var idx := _wall_cell(n, wall, i)
			if dungeon[idx] & bit:
				exits += 1
			else:
				closed.append(idx)
		_shuffle(closed)
		for idx in closed:
			if exits >= min_exits:
				break
			dungeon[idx] |= bit
			exits += 1


@warning_ignore("integer_division")
func _find_components(n: int, dungeon: PackedInt32Array) -> Array:
	var seen := PackedByteArray()
	seen.resize(n * n)
	var comps: Array = []

	for start in n * n:
		if seen[start] or dungeon[start] == 0:
			continue
		var comp := PackedInt32Array([start])  # doubles as the BFS queue
		seen[start] = 1
		var head := 0
		while head < comp.size():
			var idx := comp[head]
			head += 1
			var r := idx / n
			var c := idx % n
			for d in 4:
				if not (dungeon[idx] & DIR_BITS[d]):
					continue
				var nr: int = r + DR[d]
				var nc: int = c + DC[d]
				if nr < 0 or nr >= n or nc < 0 or nc >= n:
					continue
				var nidx := nr * n + nc
				if seen[nidx] == 0 and (dungeon[nidx] & OPP_BITS[d]):
					seen[nidx] = 1
					comp.append(nidx)
		comps.append(comp)
	return comps


## [top, bottom, left, right]
@warning_ignore("integer_division")
func _walls_touched(n: int, comp: PackedInt32Array) -> Array[bool]:
	var t: Array[bool] = [false, false, false, false]
	for idx in comp:
		var r := idx / n
		var c := idx % n
		if r == 0: t[0] = true
		if r == n - 1: t[1] = true
		if c == 0: t[2] = true
		if c == n - 1: t[3] = true
	return t


func _touches_all_walls(n: int, comp: PackedInt32Array) -> bool:
	return not _walls_touched(n, comp).has(false)


func _pick_main(n: int, comps: Array, require_all_walls: bool) -> int:
	var best := -1
	var best_size := 0
	for i in comps.size():
		var comp: PackedInt32Array = comps[i]
		if require_all_walls and not _touches_all_walls(n, comp):
			continue
		if comp.size() > best_size:
			best = i
			best_size = comp.size()
	return best


func _mark_cells(n: int, comp: PackedInt32Array) -> PackedByteArray:
	var marked := PackedByteArray()
	marked.resize(n * n)
	for idx in comp:
		marked[idx] = 1
	return marked


@warning_ignore("integer_division")
func _closest_marked(n: int, marked: PackedByteArray, target: int) -> int:
	var tr := target / n
	var tc := target % n
	var best := 0
	var best_dist := 1 << 30
	for i in n * n:
		if marked[i] == 0:
			continue
		var dist := absi(i / n - tr) + absi(i % n - tc)
		if dist < best_dist:
			best_dist = dist
			best = i
	return best


## Opens mutual doors along a Manhattan path (rows first, then columns).
@warning_ignore("integer_division")
func _carve_path(n: int, dungeon: PackedInt32Array, marked: PackedByteArray, from_idx: int, to_idx: int) -> void:
	var r := from_idx / n
	var c := from_idx % n
	var tr := to_idx / n
	var tc := to_idx % n
	while r != tr or c != tc:
		var d: int
		if r < tr: d = 2
		elif r > tr: d = 0
		elif c < tc: d = 1
		else: d = 3
		var here := r * n + c
		r += DR[d]
		c += DC[d]
		var next := r * n + c
		dungeon[here] |= DIR_BITS[d]
		dungeon[next] |= OPP_BITS[d]
		marked[next] = 1


func _connect_to_four_wall_component(n: int, dungeon: PackedInt32Array) -> void:
	var comps := _find_components(n, dungeon)
	if comps.is_empty():
		return

	var main_idx := _pick_main(n, comps, true)
	if main_idx == -1:
		main_idx = _pick_main(n, comps, false)

	var in_main := _mark_cells(n, comps[main_idx])
	var mid := n / 2
	var targets := [mid, (n - 1) * n + mid, mid * n, mid * n + n - 1]
	var touched := _walls_touched(n, comps[main_idx])
	for w in 4:
		if not touched[w]:
			_carve_path(n, dungeon, in_main, _closest_marked(n, in_main, targets[w]), targets[w])

	comps = _find_components(n, dungeon)
	main_idx = _pick_main(n, comps, true)
	if main_idx == -1:
		return

	in_main = _mark_cells(n, comps[main_idx])
	for i in comps.size():
		if i == main_idx:
			continue
		var comp: PackedInt32Array = comps[i]
		_carve_path(n, dungeon, in_main, _closest_marked(n, in_main, comp[0]), comp[0])

	# Prune anything not part of a 4-wall component
	var keep := PackedByteArray()
	keep.resize(n * n)
	for comp in _find_components(n, dungeon):
		if _touches_all_walls(n, comp):
			for idx in comp:
				keep[idx] = 1
	for i in n * n:
		if keep[i] == 0:
			dungeon[i] = 0

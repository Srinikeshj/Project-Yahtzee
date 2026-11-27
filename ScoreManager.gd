extends Node

@export var dice_group_name: String = "Die"
@export var dice_root: Node  # Optional: if set, gathers dice under this node instead of a group

# Roguelike scaling knobs (adjust from relics, upgrades, or new antes/rounds)
@export var ante_level: int = 1
@export var ante_scale_per_level: float = 0.25
@export var point_multiplier: float = 1.0
@export var flat_bonus: int = 0

# Yahtzee-inspired bonus points (scaled by roguelike multipliers)
@export var three_of_a_kind_bonus: int = 10
@export var four_of_a_kind_bonus: int = 20
@export var full_house_bonus: int = 25
@export var small_straight_bonus: int = 30
@export var large_straight_bonus: int = 40
@export var yahtzee_bonus: int = 50

var dice_list: Array[Node] = []
var total_score: int = 0
var last_hand_score: int = 0
var last_pip_sum: int = 0
var last_bonuses_awarded: Array[String] = []

signal score_updated(total_score: int, last_hand_score: int, bonuses: Array[String])


func _ready() -> void:
	refresh_dice()
	_update_score_display()


func refresh_dice() -> void:
	dice_list.clear()
	var candidates: Array[Node] = []

	if dice_root != null:
		_collect_dice_recursive(dice_root, candidates)
	else:
		candidates = get_tree().get_nodes_in_group(dice_group_name)

	for node in candidates:
		if node.has_method("get_current_value") and node not in dice_list:
			dice_list.append(node)
			if node.has_signal("rollFinished") and !node.rollFinished.is_connected(_on_die_roll_finished):
				node.rollFinished.connect(_on_die_roll_finished)


func _collect_dice_recursive(node: Node, out: Array[Node]) -> void:
	if node.has_method("get_current_value"):
		out.append(node)
	for child in node.get_children():
		_collect_dice_recursive(child, out)


func _on_die_roll_finished(_value: int) -> void:
	# Wait until all tracked dice have stopped rolling before scoring the hand
	for die in dice_list:
		if die.get("isRolling") == true:
			return
	evaluate_dice_hand(true)


func get_total_dice_value() -> int:
	if dice_list.is_empty():
		refresh_dice()

	var sum := 0
	for die in dice_list:
		if is_instance_valid(die) and die.has_method("get_current_value"):
			sum += int(die.get_current_value())
	return sum


func evaluate_dice_hand(add_to_total: bool = true) -> int:
	if dice_list.is_empty():
		refresh_dice()

	var values: Array[int] = []
	var counts: Dictionary = {1: 0, 2: 0, 3: 0, 4: 0, 5: 0, 6: 0}
	var pip_sum := 0

	for die in dice_list:
		if !is_instance_valid(die) or !die.has_method("get_current_value"):
			continue
		var val := int(die.get_current_value())
		if val > 0:
			values.append(val)
			pip_sum += val
			if counts.has(val):
				counts[val] += 1

	last_pip_sum = pip_sum
	last_bonuses_awarded.clear()

	var bonus_points := 0
	var max_of_a_kind := 0
	var has_pair := false
	var has_three := false

	for face in counts.keys():
		var c: int = counts[face]
		if c > max_of_a_kind:
			max_of_a_kind = c
		if c == 2:
			has_pair = true
		elif c == 3:
			has_three = true

	# Yahtzee (all rolled dice match and at least 2 dice in play)
	if values.size() >= 2 and max_of_a_kind == values.size():
		bonus_points += yahtzee_bonus
		last_bonuses_awarded.append("Yahtzee")
	elif max_of_a_kind >= 4:
		bonus_points += four_of_a_kind_bonus
		last_bonuses_awarded.append("Four of a Kind")
	elif max_of_a_kind >= 3:
		bonus_points += three_of_a_kind_bonus
		last_bonuses_awarded.append("Three of a Kind")

	# Full House (3 of one face + 2 of another)
	if has_three and has_pair:
		bonus_points += full_house_bonus
		last_bonuses_awarded.append("Full House")

	# Straights based on unique rolled faces
	var unique_vals: Array[int] = []
	for v in values:
		if v not in unique_vals:
			unique_vals.append(v)
	unique_vals.sort()

	var longest_run := _longest_consecutive_run(unique_vals)
	if longest_run >= 5:
		bonus_points += large_straight_bonus
		last_bonuses_awarded.append("Large Straight")
	elif longest_run >= 4:
		bonus_points += small_straight_bonus
		last_bonuses_awarded.append("Small Straight")

	var ante_mult: float = 1.0 + float(maxi(0, ante_level - 1)) * ante_scale_per_level
	var raw_points := float(pip_sum + bonus_points + flat_bonus)
	var final_hand_score := int(round(raw_points * point_multiplier * ante_mult))

	last_hand_score = final_hand_score
	if add_to_total:
		total_score += final_hand_score
		_update_score_display()
		score_updated.emit(total_score, last_hand_score, last_bonuses_awarded.duplicate())

	return final_hand_score


# ==============================================================================
# SCORE DISPLAY (TEMP PARENT TEXTEDIT - EASY TO REPLACE / STYLE LATER)
# ==============================================================================
func _update_score_display() -> void:
	var parent_text_edit := get_parent() as TextEdit
	if parent_text_edit == null:
		return

	var bonus_line := ", ".join(last_bonuses_awarded) if !last_bonuses_awarded.is_empty() else "None"
	parent_text_edit.text = (
		"Total Score: %d\n" % total_score
		+ "Last Hand: %d (Pips: %d)\n" % [last_hand_score, last_pip_sum]
		# + "Bonuses: %s\n" % bonus_line
		# + "Ante: %d | Mult: %.2fx | Flat: +%d" % [ante_level, point_multiplier, flat_bonus]
	)
# ==============================================================================


func _longest_consecutive_run(sorted_unique: Array[int]) -> int:
	if sorted_unique.is_empty():
		return 0
	var current_run := 1
	var best_run := 1
	for i in range(1, sorted_unique.size()):
		if sorted_unique[i] == sorted_unique[i - 1] + 1:
			current_run += 1
			if current_run > best_run:
				best_run = current_run
		else:
			current_run = 1
	return best_run


func advance_ante(new_ante: int = -1) -> void:
	if new_ante > 0:
		ante_level = new_ante
	else:
		ante_level += 1
	_update_score_display()


func add_multiplier(amount: float) -> void:
	point_multiplier += amount
	_update_score_display()


func add_flat_bonus(amount: int) -> void:
	flat_bonus += amount
	_update_score_display()


func reset_run_score() -> void:
	total_score = 0
	last_hand_score = 0
	last_pip_sum = 0
	ante_level = 1
	point_multiplier = 1.0
	flat_bonus = 0
	last_bonuses_awarded.clear()
	_update_score_display()

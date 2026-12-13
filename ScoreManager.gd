extends Node

@export var dice_group_name: String = "Die"
@export var dice_root: Node  # Optional: if set, gathers dice under this node instead of a group

# Roguelike scaling knobs (adjust from relics, upgrades, or new antes/rounds)
@export var ante_level: int = 1
@export var ante_scale_per_level: float = 0.25
@export var point_multiplier: float = 1.0
@export var flat_bonus: int = 0
@export var reroll_point_cost: int = 1
@export var allow_negative_score_on_reroll: bool = false

# Yahtzee-inspired bonus points (scaled by roguelike multipliers)
@export var three_of_a_kind_bonus: int = 10
@export var four_of_a_kind_bonus: int = 20
@export var full_house_bonus: int = 25
@export var small_straight_bonus: int = 30
@export var large_straight_bonus: int = 40
@export var yahtzee_bonus: int = 50

var dice_list: Array[Node] = []
var rerolls_per_die: Dictionary = {}  # die Instance ID -> rerolls left on that die
var total_score: int = 0
var last_hand_score: int = 0
var last_pip_sum: int = 0
var last_bonuses_awarded: Array[String] = []

var rerolls_remaining: int = 0
var has_rolled_this_hand: bool = false
var _hand_scored: bool = false

signal score_updated(total_score: int, last_hand_score: int, bonuses: Array[String])
signal rerolls_changed(rerolls_left: int)
signal hand_banked(hand_score: int, total: int)


func _ready() -> void:
	refresh_dice()
	reset_hand_rerolls()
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
			var die_id := node.get_instance_id()
			if !rerolls_per_die.has(die_id):
				rerolls_per_die[die_id] = _get_die_base_rerolls(node)
			if node.has_signal("rollFinished") and !node.rollFinished.is_connected(_on_die_roll_finished):
				node.rollFinished.connect(_on_die_roll_finished)
			if node.has_signal("rerollRequested") and !node.rerollRequested.is_connected(_on_die_reroll_requested):
				node.rerollRequested.connect(_on_die_reroll_requested)

	_recalculate_total_rerolls()


func _get_die_base_rerolls(die: Node) -> int:
	if is_instance_valid(die) and die.has_method("get_starting_rerolls"):
		return int(die.get_starting_rerolls())
	return 1


func _get_die_reroll_cost(die: Node) -> int:
	if is_instance_valid(die) and die.has_method("get_reroll_cost"):
		return int(die.get_reroll_cost(reroll_point_cost))
	return reroll_point_cost


func _recalculate_total_rerolls() -> void:
	var sum := 0
	for die in dice_list:
		if is_instance_valid(die):
			sum += int(rerolls_per_die.get(die.get_instance_id(), 0))
	rerolls_remaining = sum


func get_die_rerolls(die: Node) -> int:
	if !is_instance_valid(die):
		return 0
	return int(rerolls_per_die.get(die.get_instance_id(), 0))


func reset_hand_rerolls() -> void:
	if dice_list.is_empty():
		refresh_dice()

	rerolls_per_die.clear()
	for die in dice_list:
		if is_instance_valid(die):
			rerolls_per_die[die.get_instance_id()] = _get_die_base_rerolls(die)

	_recalculate_total_rerolls()
	has_rolled_this_hand = false
	_hand_scored = false
	rerolls_changed.emit(rerolls_remaining)
	print_debug("Hand reset. Rerolls per die: ", rerolls_per_die, " | Total rerolls: ", rerolls_remaining)
	_update_score_display()


func roll_all_dice() -> void:
	if dice_list.is_empty():
		refresh_dice()
	if _any_die_rolling():
		return

	# First roll of the hand starts with each die's reroll count and does not spend a reroll
	if !has_rolled_this_hand or _hand_scored:
		reset_hand_rerolls()
		has_rolled_this_hand = true
		for die in dice_list:
			if is_instance_valid(die) and die.has_method("_roll"):
				die._roll()
		print_debug("Initial roll all. Rerolls per die: ", rerolls_per_die, " | Total rerolls: ", rerolls_remaining)
		_update_score_display()
		return

	# Rerolling all dice after the first roll: spend 1 reroll from each eligible die
	var dice_to_reroll: Array[Node] = []
	var total_cost := 0
	for die in dice_list:
		if !is_instance_valid(die):
			continue
		var die_id := die.get_instance_id()
		if int(rerolls_per_die.get(die_id, 0)) > 0:
			dice_to_reroll.append(die)
			total_cost += _get_die_reroll_cost(die)

	if dice_to_reroll.is_empty():
		print_debug("No per-die rerolls left to reroll all. Rerolls per die: ", rerolls_per_die, " | Total rerolls: ", rerolls_remaining)
		return

	if !allow_negative_score_on_reroll and total_score < total_cost:
		print_debug("Not enough points to reroll all (cost: ", total_cost, ") | Total rerolls: ", rerolls_remaining)
		return

	total_score -= total_cost
	if !allow_negative_score_on_reroll:
		total_score = max(0, total_score)

	for die in dice_to_reroll:
		var die_id := die.get_instance_id()
		rerolls_per_die[die_id] = max(0, int(rerolls_per_die.get(die_id, 0)) - 1)
		if die.has_method("_roll"):
			die._roll()

	_recalculate_total_rerolls()
	rerolls_changed.emit(rerolls_remaining)
	print_debug("Rerolled all (", dice_to_reroll.size(), " dice). Rerolls per die: ", rerolls_per_die, " | Total rerolls: ", rerolls_remaining)
	_update_score_display()
	score_updated.emit(total_score, last_hand_score, last_bonuses_awarded.duplicate())


func _on_die_reroll_requested(die: Node) -> void:
	if !is_instance_valid(die) or _any_die_rolling():
		return

	# If no roll has happened yet in this hand, treat clicking a die as the initial roll
	if !has_rolled_this_hand or _hand_scored:
		roll_all_dice()
		return

	var die_id := die.get_instance_id()
	var die_rerolls := int(rerolls_per_die.get(die_id, 0))
	if die_rerolls <= 0:
		print_debug("No rerolls remaining on die ", die.name, " | Rerolls per die: ", rerolls_per_die, " | Total rerolls: ", rerolls_remaining)
		return

	var cost := _get_die_reroll_cost(die)
	if !allow_negative_score_on_reroll and total_score < cost:
		print_debug("Not enough points to reroll (cost: ", cost, ") | Total rerolls: ", rerolls_remaining)
		return

	total_score -= cost
	if !allow_negative_score_on_reroll:
		total_score = max(0, total_score)

	rerolls_per_die[die_id] = die_rerolls - 1
	_recalculate_total_rerolls()
	rerolls_changed.emit(rerolls_remaining)

	if die.has_method("_roll"):
		die._roll()

	print_debug("Rerolled die ", die.name, " (left on die: ", rerolls_per_die[die_id], "). Rerolls per die: ", rerolls_per_die, " | Total rerolls: ", rerolls_remaining)
	_update_score_display()
	score_updated.emit(total_score, last_hand_score, last_bonuses_awarded.duplicate())


func can_score_early() -> bool:
	return has_rolled_this_hand and !_hand_scored and !_any_die_rolling()


func score_early() -> int:
	if !can_score_early():
		return 0
	return _commit_current_hand()


func _any_die_rolling() -> bool:
	for die in dice_list:
		if is_instance_valid(die) and die.get("isRolling") == true:
			return true
	return false


func _collect_dice_recursive(node: Node, out: Array[Node]) -> void:
	if node.has_method("get_current_value"):
		out.append(node)
	for child in node.get_children():
		_collect_dice_recursive(child, out)


func _on_die_roll_finished(_value: int) -> void:
	if _any_die_rolling():
		return
	# Preview current hand score while rerolls are still available; commit once rerolls run out
	evaluate_dice_hand(false)
	if rerolls_remaining <= 0 and !_hand_scored:
		_commit_current_hand()
	else:
		_update_score_display()


func _commit_current_hand() -> int:
	var hand_pts := evaluate_dice_hand(false)
	last_hand_score = hand_pts
	total_score += hand_pts
	_hand_scored = true
	_update_score_display()
	score_updated.emit(total_score, last_hand_score, last_bonuses_awarded.duplicate())
	hand_banked.emit(hand_pts, total_score)
	return hand_pts


func get_total_dice_value() -> int:
	if dice_list.is_empty():
		refresh_dice()

	var sum := 0
	for die in dice_list:
		if is_instance_valid(die) and die.has_method("get_current_value"):
			sum += int(die.get_current_value())
	return sum


# Modular hook for per-die and per-value contributions
func _evaluate_die_contribution(die: Node, val: int) -> Dictionary:
	var die_flat := 0
	var die_mult := 1.0

	if die.has_method("get_value_flat_bonus"):
		die_flat += int(die.get_value_flat_bonus(val))
	if die.has_method("get_value_multiplier"):
		die_mult *= float(die.get_value_multiplier(val))

	# Add per-value triggers here (e.g., rolling 6s or 1s grants special effects)
	return {
		"pips": val,
		"flat": die_flat,
		"mult": die_mult
	}


func evaluate_dice_hand(add_to_total: bool = true) -> int:
	if dice_list.is_empty():
		refresh_dice()

	var values: Array[int] = []
	var counts: Dictionary = {1: 0, 2: 0, 3: 0, 4: 0, 5: 0, 6: 0}
	var pip_sum := 0
	var per_die_flat := 0
	var per_die_mult := 1.0

	for die in dice_list:
		if !is_instance_valid(die) or !die.has_method("get_current_value"):
			continue
		var val := int(die.get_current_value())
		if val > 0:
			values.append(val)
			if counts.has(val):
				counts[val] += 1

			var contrib := _evaluate_die_contribution(die, val)
			pip_sum += int(contrib.get("pips", val))
			per_die_flat += int(contrib.get("flat", 0))
			per_die_mult *= float(contrib.get("mult", 1.0))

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
	if values.size() >= 5 and max_of_a_kind >= 5: # == values.size():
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
	var raw_points := float(pip_sum + bonus_points + flat_bonus + per_die_flat)
	var final_hand_score := int(round(raw_points * point_multiplier * per_die_mult * ante_mult))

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
		"Total Score: %d | Rerolls Left: %d\n" % [total_score, rerolls_remaining]
		+ "Last Hand: %d (Pips: %d) | Reroll Cost: %d\n" % [last_hand_score, last_pip_sum, reroll_point_cost]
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
	reset_hand_rerolls()


func _on_b_roll_pressed() -> void:
	roll_all_dice()


func _on_b_score_pressed() -> void:
	score_early()

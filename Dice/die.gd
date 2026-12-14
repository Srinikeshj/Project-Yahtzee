class_name Die
extends RigidBody3D

@onready var raycasts = $RayCasts.get_children()

@export var config: DieConfig

var startPos: Vector3
var rollStrength: float = 30.0

var isRolling: bool = false
var isNoRoll: bool = false
var canRerollMidRoll: bool = false  # Toggle this from your power-up system

@export var settleLinearThreshold: float = 1.2
@export var settleAngularThreshold: float = 2.0
@export var fastFinishDamping: float = 6.0
@export var sleepLinearSpeed: float = 0.15
@export var sleepAngularSpeed: float = 0.15
@export var autoRerollStrengthMultiplier: float = 0.1

var _defaultLinearDamp: float = 0.0
var _defaultAngularDamp: float = 0.0
var _pendingValue: int = 0
var _landedHandled: bool = false
var _lastRolledValue: int = 0

signal rollFinished(value: int)
signal noRollEntered(predictedValue: int)
signal rerollRequested(die: Node)


func _ready() -> void:
	if config == null:
		config = DieConfig.new()
	startPos = global_position
	_defaultLinearDamp = linear_damp
	_defaultAngularDamp = angular_damp
	input_ray_pickable = true
	input_event.connect(_on_input_event)


func _on_input_event(_camera: Node, event: InputEvent, _event_position: Vector3, _normal: Vector3, _shape_idx: int) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if !isRolling:
			rerollRequested.emit(self)
		elif canRerollMidRoll:
			reroll_from_powerup()


func _roll(strength: float = -1.0) -> void:
	var cfg_strength := config.roll_strength_override if config != null else -1.0
	var base_strength := cfg_strength if cfg_strength > 0.0 else rollStrength
	var power := base_strength if strength < 0.0 else strength

	sleeping = false
	freeze = false
	isRolling = true
	isNoRoll = false
	_landedHandled = false
	_pendingValue = 0
	_lastRolledValue = 0

	linear_damp = _defaultLinearDamp
	angular_damp = _defaultAngularDamp

	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO

	# Random starting rotation
	transform.basis = Basis(Vector3.RIGHT, randf_range(0.0, TAU)) * transform.basis
	transform.basis = Basis(Vector3.UP, randf_range(0.0, TAU)) * transform.basis
	transform.basis = Basis(Vector3.FORWARD, randf_range(0.0, TAU)) * transform.basis

	# Die throw
	var throwVector := Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)).normalized()
	angular_velocity = throwVector * (power * 0.5)
	apply_central_impulse(throwVector * power)


func reroll_from_powerup() -> void:
	if !canRerollMidRoll:
		return
	canRerollMidRoll = false
	_roll()


func get_current_value() -> int:
	if !isRolling and _lastRolledValue != 0:
		return _lastRolledValue
	return _get_favored_value()


func get_starting_rerolls(default_rerolls: int) -> int:
	if config != null and config.rerolls_per_hand_override >= 0:
		return config.rerolls_per_hand_override
	return max(0, default_rerolls)


func get_roll_cost(default_roll_cost: int) -> int:
	if config != null and config.roll_cost_override >= 0:
		return config.roll_cost_override
	return default_roll_cost


func get_reroll_cost(default_reroll_cost: int) -> int:
	if config != null and config.reroll_cost_override >= 0:
		return config.reroll_cost_override
	return default_reroll_cost


func get_value_flat_bonus(value: int) -> int:
	if config == null:
		return 0
	return int(config.face_flat_bonuses.get(value, 0))


func get_value_multiplier(value: int) -> float:
	if config == null:
		return 1.0
	return float(config.face_multipliers.get(value, 1.0))


func _physics_process(_delta: float) -> void:
	if !isRolling or freeze or _landedHandled:
		return

	var linSpeed := linear_velocity.length()
	var angSpeed := angular_velocity.length()
	var candidate := _get_favored_value()
	var slowEnough := linSpeed <= settleLinearThreshold and angSpeed <= settleAngularThreshold

	# Enter "no roll" right before settling on a clear face
	if candidate != 0 and slowEnough and !isNoRoll:
		_pendingValue = candidate
		_enter_no_roll(_pendingValue)

	# Speed up the final settle once a face is favored and slowing down
	if candidate != 0 and slowEnough:
		linear_damp = max(linear_damp, fastFinishDamping)
		angular_damp = max(angular_damp, fastFinishDamping)

	# Trigger landing once motion nearly stops (whether a valid face was hit or not)
	if linSpeed < sleepLinearSpeed and angSpeed < sleepAngularSpeed:
		_landedHandled = true
		_handle_landed()


func _enter_no_roll(predictedValue: int) -> void:
	isNoRoll = true
	noRollEntered.emit(predictedValue)
	print_debug("No roll! Locked onto: ", predictedValue)


func _get_favored_value() -> int:
	for raycast in raycasts:
		if raycast.is_colliding():
			return raycast.oppSide
	return 0


func _handle_landed() -> void:
	var result := _get_favored_value()
	if result != 0:
		_lastRolledValue = result
		isRolling = false
		isNoRoll = false
		linear_damp = _defaultLinearDamp
		angular_damp = _defaultAngularDamp
		sleeping = true
		rollFinished.emit(result)
		print_debug("Done: ", result)
	elif !isNoRoll:
		print_debug("No valid face on landing—rerolling with lower power")
		call_deferred("_roll", rollStrength * autoRerollStrengthMultiplier)
	else:
		# Fallback if locked in no-roll without a raycast hit
		isRolling = false
		isNoRoll = false
		linear_damp = _defaultLinearDamp
		angular_damp = _defaultAngularDamp


func _on_sleeping_state_changed() -> void:
	if sleeping and isRolling and !_landedHandled:
		_landedHandled = true
		call_deferred("_handle_landed")

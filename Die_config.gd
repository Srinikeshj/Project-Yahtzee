class_name DieConfig
extends Resource

## Set to -1 to inherit the score manager's default roll cost.
@export var roll_cost_override: int = -1

## Set to -1 to inherit the score manager's default reroll cost.
@export var reroll_cost_override: int = -1

## Set to -1 to inherit the score manager's default rerolls per hand.
@export var rerolls_per_hand_override: int = -1

## Optional custom throw impulse; set <= 0 to use the Die's rollStrength.
@export var roll_strength_override: float = -1.0

## Per-face flat point bonuses, e.g. {6: 15, 1: -5}.
@export var face_flat_bonuses: Dictionary = {}

## Per-face multipliers, e.g. {6: 1.5}.
@export var face_multipliers: Dictionary = {}

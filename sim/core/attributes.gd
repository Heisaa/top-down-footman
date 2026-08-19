class_name Attributes
extends RefCounted

## Attribute registry (L2 1.1). Item 1 owns it; items 3, 4, 6 consume it.
##
## Scale: 0..100 floats, neutral baseline 50 (scenario JSON writes the same scale).
## INVARIANT 12: every attribute here appears in CONSUMERS against at least one
## mechanic, and every mechanic reading an attribute is listed there.
## Both directions are checked by tools/ci_attributes.gd.

enum A {
	TOP_SPEED, ACCELERATION, AGILITY, STAMINA, STRENGTH, JUMPING,
	FIRST_TOUCH, CLOSE_CONTROL, SHORT_PASSING, LONG_PASSING, CROSSING,
	FINISHING, LONG_SHOTS, HEADING, CURVE, WEAK_FOOT,
	TACKLING, MARKING,
	COMPOSURE, DECISIONS, ANTICIPATION, OFF_BALL, WORK_RATE, AGGRESSION,
	REFLEXES, HANDLING, REACH, GK_POSITIONING, DISTRIBUTION, COMMAND_OF_AREA,
}

const COUNT := 30
const DEFAULT := 50.0

const NAMES: PackedStringArray = [
	"top_speed", "acceleration", "agility", "stamina", "strength", "jumping",
	"first_touch", "close_control", "short_passing", "long_passing", "crossing",
	"finishing", "long_shots", "heading", "curve", "weak_foot",
	"tackling", "marking",
	"composure", "decisions", "anticipation", "off_ball", "work_rate", "aggression",
	"reflexes", "handling", "reach", "gk_positioning", "distribution", "command_of_area",
]

## attribute -> mechanics that read it. Kept in sync with the source by CI.
const CONSUMERS := {
	A.TOP_SPEED: [Mechanics.M.LOCOMOTION],
	A.ACCELERATION: [Mechanics.M.LOCOMOTION],
	A.AGILITY: [Mechanics.M.LOCOMOTION, Mechanics.M.DRIBBLE],
	A.STAMINA: [Mechanics.M.STAMINA],
	A.STRENGTH: [Mechanics.M.KICK, Mechanics.M.TACKLE, Mechanics.M.AERIAL_DUEL, Mechanics.M.SHIELD, Mechanics.M.HEADER, Mechanics.M.GROUND_DUEL],
	A.JUMPING: [Mechanics.M.LOCOMOTION, Mechanics.M.HEADER, Mechanics.M.AERIAL_DUEL],
	A.FIRST_TOUCH: [Mechanics.M.FIRST_TOUCH],
	A.CLOSE_CONTROL: [Mechanics.M.DRIBBLE, Mechanics.M.TACKLE, Mechanics.M.SHIELD],
	# OFF_BALL reads it too, and not as a skill multiplier: a runner asking
	# "will this pass find me here" is asking about the CARRIER's passing, which
	# is the coordinate Belief.pass_success is stored against (6.2.1).
	A.SHORT_PASSING: [Mechanics.M.KICK, Mechanics.M.OFF_BALL],
	A.LONG_PASSING: [Mechanics.M.KICK],
	A.CROSSING: [Mechanics.M.KICK, Mechanics.M.RESTART],
	A.FINISHING: [Mechanics.M.KICK, Mechanics.M.RESTART, Mechanics.M.SET_PIECE_PEN],
	A.LONG_SHOTS: [Mechanics.M.KICK],
	A.HEADING: [Mechanics.M.HEADER],
	A.CURVE: [Mechanics.M.KICK],
	A.WEAK_FOOT: [Mechanics.M.KICK],
	A.TACKLING: [Mechanics.M.TACKLE, Mechanics.M.FOUL],
	A.MARKING: [Mechanics.M.OFF_BALL],
	A.COMPOSURE: [Mechanics.M.KICK, Mechanics.M.ON_BALL_DECISION],
	A.DECISIONS: [Mechanics.M.ON_BALL_DECISION],
	A.ANTICIPATION: [Mechanics.M.INTERCEPTION, Mechanics.M.LOOSE_BALL, Mechanics.M.OFF_BALL, Mechanics.M.GK_POSITIONING],
	A.OFF_BALL: [Mechanics.M.OFF_BALL],
	A.WORK_RATE: [Mechanics.M.LOOSE_BALL, Mechanics.M.OFF_BALL],
	# OFF_BALL reads it as risk appetite: 6.4.1's lambda_turnover, which is what
	# decides whether a low-probability option into a good cell is worth offering.
	A.AGGRESSION: [Mechanics.M.FOUL, Mechanics.M.OFF_BALL],
	A.REFLEXES: [Mechanics.M.GK_HANDS],
	A.HANDLING: [Mechanics.M.GK_HANDS],
	A.REACH: [Mechanics.M.GK_HANDS],
	A.GK_POSITIONING: [Mechanics.M.GK_POSITIONING],
	A.DISTRIBUTION: [Mechanics.M.KICK],
	A.COMMAND_OF_AREA: [Mechanics.M.GK_POSITIONING, Mechanics.M.AERIAL_DUEL],
}

static func id_of(n: String) -> int:
	var i := NAMES.find(n)
	return i

static func name_of(a: int) -> String:
	return NAMES[a]

static func neutral_block() -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(COUNT)
	b.fill(DEFAULT)
	return b

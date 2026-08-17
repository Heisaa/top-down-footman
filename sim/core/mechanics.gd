class_name Mechanics
extends RefCounted

## Flat mechanic registry (L3 1.7.7). Every mechanic declares its owning layer,
## its hard prerequisites (the plan's dependency list, made executable), and the
## directory holding its interface + implementations.
##
## INVARIANT 6: stubs are permanent. Every mechanic keeps both implementations
## behind one interface for the life of the project.

enum M {
	BALL_PHYSICS, LOCOMOTION, KICK, FIRST_TOUCH, DRIBBLE, HEADER, GK_HANDS,        # L3
	INTERCEPTION, TACKLE, SHIELD, GROUND_DUEL, AERIAL_DUEL, LOOSE_BALL,            # L4
	OFFSIDE, FOUL, RESTART,                                                        # L5
	OFF_BALL, ON_BALL_DECISION, GK_POSITIONING,                                    # L6
	TEAM_SHAPE, PRESS, PHASE,                                                      # L7
	SET_PIECE_CORNER, SET_PIECE_FK, SET_PIECE_THROW, SET_PIECE_PEN,                # L8
	STAMINA, MOMENTUM, SUBSTITUTION,                                               # L9
}

const COUNT := 29

enum Mode { STUB, REAL }

## layer   : owning L1 item
## requires: hard prerequisites; a pinning that breaks the closure is rejected at load
## dir     : sim/mechanics/<dir>/ (rules mechanics live under sim/rules/)
## has_real: a real implementation exists in the tree today
const META := {
	M.BALL_PHYSICS: {"layer": 3, "requires": [], "dir": "ball", "has_real": true, "core": true},
	M.LOCOMOTION: {"layer": 3, "requires": [], "dir": "locomotion", "has_real": true, "core": true},
	M.KICK: {"layer": 3, "requires": [M.BALL_PHYSICS], "dir": "kick", "has_real": true, "core": false},
	M.FIRST_TOUCH: {"layer": 3, "requires": [M.BALL_PHYSICS, M.LOCOMOTION], "dir": "first_touch", "has_real": true, "core": false},
	M.DRIBBLE: {"layer": 3, "requires": [M.BALL_PHYSICS, M.LOCOMOTION, M.FIRST_TOUCH], "dir": "dribble", "has_real": true, "core": false},
	M.HEADER: {"layer": 3, "requires": [M.BALL_PHYSICS, M.LOCOMOTION], "dir": "header", "has_real": true, "core": false},
	M.GK_HANDS: {"layer": 3, "requires": [M.BALL_PHYSICS, M.LOCOMOTION], "dir": "gk_hands", "has_real": true, "core": false},

	M.INTERCEPTION: {"layer": 4, "requires": [M.BALL_PHYSICS, M.LOCOMOTION], "dir": "interception", "has_real": true, "core": false},
	M.TACKLE: {"layer": 4, "requires": [M.BALL_PHYSICS, M.LOCOMOTION], "dir": "tackle", "has_real": true, "core": false},
	M.SHIELD: {"layer": 4, "requires": [M.BALL_PHYSICS, M.LOCOMOTION], "dir": "shield", "has_real": true, "core": false},
	M.GROUND_DUEL: {"layer": 4, "requires": [M.BALL_PHYSICS, M.LOCOMOTION], "dir": "ground_duel", "has_real": true, "core": false},
	M.AERIAL_DUEL: {"layer": 4, "requires": [M.BALL_PHYSICS, M.HEADER], "dir": "aerial_duel", "has_real": true, "core": false},
	M.LOOSE_BALL: {"layer": 4, "requires": [M.BALL_PHYSICS, M.LOCOMOTION], "dir": "loose_ball", "has_real": true, "core": false},

	M.OFFSIDE: {"layer": 5, "requires": [M.KICK], "dir": "offside", "has_real": true, "core": false},
	M.FOUL: {"layer": 5, "requires": [M.BALL_PHYSICS, M.LOCOMOTION], "dir": "foul", "has_real": true, "core": false},
	M.RESTART: {"layer": 5, "requires": [M.BALL_PHYSICS, M.LOCOMOTION], "dir": "restart", "has_real": true, "core": false},

	M.OFF_BALL: {"layer": 6, "requires": [M.LOCOMOTION], "dir": "off_ball", "has_real": false, "core": false},
	M.ON_BALL_DECISION: {"layer": 6, "requires": [M.LOCOMOTION, M.KICK], "dir": "on_ball_decision", "has_real": false, "core": false},
	M.GK_POSITIONING: {"layer": 6, "requires": [M.LOCOMOTION], "dir": "gk_positioning", "has_real": false, "core": false},

	M.TEAM_SHAPE: {"layer": 7, "requires": [M.OFF_BALL], "dir": "team_shape", "has_real": false, "core": false},
	M.PRESS: {"layer": 7, "requires": [M.OFF_BALL], "dir": "press", "has_real": false, "core": false},
	M.PHASE: {"layer": 7, "requires": [M.OFF_BALL], "dir": "phase", "has_real": false, "core": false},

	M.SET_PIECE_CORNER: {"layer": 8, "requires": [M.KICK, M.RESTART], "dir": "set_piece_corner", "has_real": false, "core": false},
	M.SET_PIECE_FK: {"layer": 8, "requires": [M.KICK, M.RESTART], "dir": "set_piece_fk", "has_real": false, "core": false},
	M.SET_PIECE_THROW: {"layer": 8, "requires": [M.RESTART], "dir": "set_piece_throw", "has_real": false, "core": false},
	M.SET_PIECE_PEN: {"layer": 8, "requires": [M.KICK, M.RESTART], "dir": "set_piece_pen", "has_real": false, "core": false},

	M.STAMINA: {"layer": 9, "requires": [M.LOCOMOTION], "dir": "stamina", "has_real": false, "core": false},
	M.MOMENTUM: {"layer": 9, "requires": [], "dir": "momentum", "has_real": false, "core": false},
	M.SUBSTITUTION: {"layer": 9, "requires": [], "dir": "substitution", "has_real": false, "core": false},
}

const NAMES: PackedStringArray = [
	"BALL_PHYSICS", "LOCOMOTION", "KICK", "FIRST_TOUCH", "DRIBBLE", "HEADER", "GK_HANDS",
	"INTERCEPTION", "TACKLE", "SHIELD", "GROUND_DUEL", "AERIAL_DUEL", "LOOSE_BALL",
	"OFFSIDE", "FOUL", "RESTART",
	"OFF_BALL", "ON_BALL_DECISION", "GK_POSITIONING",
	"TEAM_SHAPE", "PRESS", "PHASE",
	"SET_PIECE_CORNER", "SET_PIECE_FK", "SET_PIECE_THROW", "SET_PIECE_PEN",
	"STAMINA", "MOMENTUM", "SUBSTITUTION",
]

static func name_of(m: int) -> String:
	return NAMES[m]

static func id_of(n: String) -> int:
	return NAMES.find(n.to_upper())

static func layer_of(m: int) -> int:
	return int(META[m]["layer"])

static func requires_of(m: int) -> Array:
	return META[m]["requires"]

static func dir_of(m: int) -> String:
	return String(META[m]["dir"])

static func has_real(m: int) -> bool:
	return bool(META[m]["has_real"])

static func of_layer(layer: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	for m in range(COUNT):
		if layer_of(m) == layer:
			out.append(m)
	return out

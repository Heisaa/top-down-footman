class_name RestartState
extends RefCounted

enum Kind { NONE, KICKOFF, THROW_IN, GOAL_KICK, CORNER, FREE_KICK, PENALTY, DROPPED_BALL }

const KIND_NAMES: PackedStringArray = [
	"NONE", "KICKOFF", "THROW_IN", "GOAL_KICK", "CORNER", "FREE_KICK", "PENALTY", "DROPPED_BALL"]

var kind: int = Kind.NONE
var team: int = 0                  # team taking the restart
var pos: Vector3 = Vector3.ZERO    # where the ball is placed
var taker: int = -1
var setup_ticks: int = 0           # ticks remaining of the mandated setup
var ball_placed: bool = false
var opponent_distance: float = 9.15
var started_tick: int = -1
var awarded_for: String = ""       # free-form reason, for the event log

func clear() -> void:
	kind = Kind.NONE
	team = 0
	pos = Vector3.ZERO
	taker = -1
	setup_ticks = 0
	ball_placed = false
	opponent_distance = 9.15
	started_tick = -1
	awarded_for = ""

func copy_from(o: RestartState) -> void:
	kind = o.kind
	team = o.team
	pos = o.pos
	taker = o.taker
	setup_ticks = o.setup_ticks
	ball_placed = o.ball_placed
	opponent_distance = o.opponent_distance
	started_tick = o.started_tick
	awarded_for = o.awarded_for

func kind_name() -> String:
	return KIND_NAMES[kind]

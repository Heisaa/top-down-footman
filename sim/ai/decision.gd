class_name Decision
extends RefCounted

## L3 6.1.2 — what a player decided, and until when.
##
## Pure data, one per player, held in `PlayerState.decision`. It is NOT a new
## authority: locomotion and the contact dispatcher keep reading `intent`,
## `move_target` and `kick_intent` exactly as they do today. This is what those
## fields are DERIVED from, plus the two numbers the commitment test needs
## (6.5): when the commitment expires, and the score below which it breaks early.
##
## `Decision.kind == PASS` and "a PASS event was emitted" are different
## populations — item 3 only strikes the ball inside a stride window (3.4) — and
## the gap between them is a metric (`intent_conversion`, 6.11.3), not an error.

enum Kind { PASS, SHOOT, DRIBBLE, CLEAR, HOLD, MOVE }

const KIND_NAMES: PackedStringArray = ["PASS", "SHOOT", "DRIBBLE", "CLEAR", "HOLD", "MOVE"]

var kind: int = Kind.HOLD
var target: Vector3 = Vector3.ZERO
var target_player: int = -1        # receiver, marked opponent, or -1
var score: float = 0.0             # the winning option's score, for the abort test
var runner_up: float = 0.0         # second best, for the dithering diagnostic
var decided_tick: int = -1
var commit_until: int = -1         # 6.5.1
var abort_below: float = 0.0       # score floor; below it the commitment breaks early

func clear() -> void:
	kind = Kind.HOLD
	target = Vector3.ZERO
	target_player = -1
	score = 0.0
	runner_up = 0.0
	decided_tick = -1
	commit_until = -1
	abort_below = 0.0

func copy_from(o: Decision) -> void:
	kind = o.kind
	target = o.target
	target_player = o.target_player
	score = o.score
	runner_up = o.runner_up
	decided_tick = o.decided_tick
	commit_until = o.commit_until
	abort_below = o.abort_below

## Is this decision still binding at `tick`? The score test lives with the caller,
## which is the only place that can recompute it.
func committed_at(tick: int) -> bool:
	return decided_tick >= 0 and tick < commit_until

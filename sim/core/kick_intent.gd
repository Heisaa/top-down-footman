class_name KickIntent
extends RefCounted

## What a player is trying to do to the ball. Shared by the stub and the physical
## kick resolver (L2 2.2) — nothing downstream can tell which one ran.

enum Kind { PASS, THROUGH_BALL, CROSS, SHOT, CLEAR, GK_DISTRIBUTION, SET_PIECE }

var kind: int = Kind.PASS
var target: Vector3 = Vector3.ZERO
var lofted: bool = false
var urgency: float = 0.3          # 0 = composed, 1 = panicked / first-time
var receiver: int = -1            # intended receiver, -1 if none
var pace: float = 1.0             # multiplier on the solved launch speed

func duplicate_intent() -> KickIntent:
	var k := KickIntent.new()
	k.kind = kind
	k.target = target
	k.lofted = lofted
	k.urgency = urgency
	k.receiver = receiver
	k.pace = pace
	return k

static func make(kind_: int, target_: Vector3, lofted_: bool = false, urgency_: float = 0.3,
		receiver_: int = -1, pace_: float = 1.0) -> KickIntent:
	var k := KickIntent.new()
	k.kind = kind_
	k.target = target_
	k.lofted = lofted_
	k.urgency = urgency_
	k.receiver = receiver_
	k.pace = pace_
	return k

func is_shot() -> bool:
	return kind == Kind.SHOT

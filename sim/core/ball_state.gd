class_name BallState
extends RefCounted

## INVARIANT 1: no owner / carrier / possessed_by field, ever. Possession is a
## derived read-only query (WorldState.possession_*), never an authority over
## ball position. `pos` is written only inside sim/mechanics/ball/.

var pos: Vector3 = Vector3(52.5, 0.11, 34.0)
var vel: Vector3 = Vector3.ZERO
var spin: Vector3 = Vector3.ZERO          # rad/s, right-handed about each axis
var last_toucher: int = -1
var last_touch_tick: int = -1
var last_deliberate_toucher: int = -1     # last non-deflection contact
var last_deliberate_tick: int = -1
var rolling: bool = false                 # false while skidding (v != wr)

func copy_from(o: BallState) -> void:
	pos = o.pos
	vel = o.vel
	spin = o.spin
	last_toucher = o.last_toucher
	last_touch_tick = o.last_touch_tick
	last_deliberate_toucher = o.last_deliberate_toucher
	last_deliberate_tick = o.last_deliberate_tick
	rolling = o.rolling

func duplicate_state() -> BallState:
	var b := BallState.new()
	b.copy_from(self)
	return b

func speed() -> float:
	return vel.length()

func ground_speed() -> float:
	return Vector2(vel.x, vel.z).length()

func is_grounded() -> bool:
	return pos.y <= Pitch.BALL_RADIUS + 0.005 and absf(vel.y) < 0.6

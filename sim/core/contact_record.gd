class_name ContactRecord
extends RefCounted

## L2 4.9 — the boundary between item 4 and item 5. Contest mechanics emit these;
## they never judge legality. The referee consumes them and decides.

var aggressor: int = -1
var victim: int = -1
var ball_played_first: bool = false
var closing_speed: float = 0.0
var approach_angle: float = 0.0      # radians between victim facing and contact dir; PI = from behind
var contact_point: Vector3 = Vector3.ZERO
var tick: int = 0
var in_penalty_area_of: int = -1     # team whose area the contact happened in, or -1

static func make(aggressor_: int, victim_: int, ball_first: bool, closing: float,
		angle: float, point: Vector3, tick_: int) -> ContactRecord:
	var c := ContactRecord.new()
	c.aggressor = aggressor_
	c.victim = victim_
	c.ball_played_first = ball_first
	c.closing_speed = closing
	c.approach_angle = angle
	c.contact_point = point
	c.tick = tick_
	if Pitch.in_penalty_area(0, point):
		c.in_penalty_area_of = 0
	elif Pitch.in_penalty_area(1, point):
		c.in_penalty_area_of = 1
	return c

func from_behind() -> bool:
	return approach_angle > 2.0

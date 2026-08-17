class_name InterceptSolution
extends RefCounted

var ok: bool = false
var point: Vector3 = Vector3.ZERO
var ball_time: float = 0.0      # seconds until the ball reaches `point`
var player_time: float = 0.0    # seconds until the player reaches `point`
var margin: float = 0.0         # ball_time - player_time; > 0 means comfortable

static func none() -> InterceptSolution:
	return InterceptSolution.new()

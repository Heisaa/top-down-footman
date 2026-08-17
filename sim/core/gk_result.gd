class_name GkResult
extends RefCounted

enum Action { MISS, HOLD, PARRY, PUNCH }

var action: int = Action.MISS
var vel: Vector3 = Vector3.ZERO
var spin: Vector3 = Vector3.ZERO

static func make(a: int, v: Vector3, s: Vector3 = Vector3.ZERO) -> GkResult:
	var r := GkResult.new()
	r.action = a
	r.vel = v
	r.spin = s
	return r

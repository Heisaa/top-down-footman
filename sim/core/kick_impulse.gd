class_name KickImpulse
extends RefCounted

## Result of a strike, shared by the stub and physical kick resolvers (L2 2.2).
## The dispatcher turns launch_vel into an impulse on the free ball; nothing here
## ever sets ball position.

var launch_vel: Vector3 = Vector3.ZERO
var spin: Vector3 = Vector3.ZERO
var quality: float = 1.0
var scuffed: bool = false
var made_contact: bool = true

static func make(v: Vector3, spin_: Vector3, quality_: float = 1.0, scuffed_: bool = false) -> KickImpulse:
	var k := KickImpulse.new()
	k.launch_vel = v
	k.spin = spin_
	k.quality = quality_
	k.scuffed = scuffed_
	return k

static func none() -> KickImpulse:
	var k := KickImpulse.new()
	k.made_contact = false
	return k

class_name TackleResult
extends RefCounted

## A tackle applies an impulse to a free ball and does not transfer possession —
## there is no possession to transfer (L2 4.4). Success means dislodged.

var made_contact_with_ball: bool = false
var ball_vel: Vector3 = Vector3.ZERO
var ball_spin: Vector3 = Vector3.ZERO
var dislodged: bool = false
var record: ContactRecord = null

class_name TouchResult
extends RefCounted

## First-touch outcome (L2 3.6): residual ball velocity out. No possession is
## conferred — the ball is loose after the touch exactly as it was before it.

var vel: Vector3 = Vector3.ZERO
var spin: Vector3 = Vector3.ZERO
var retained: bool = false     # ball left inside the control radius
var quality: float = 0.0

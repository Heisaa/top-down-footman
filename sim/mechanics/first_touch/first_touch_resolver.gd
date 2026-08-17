class_name FirstTouchResolver
extends RefCounted

## L2 3.6. Incoming speed, height, angle and strike quality in; residual ball
## velocity out. No possession is conferred — the ball is loose after a touch
## exactly as before it; the only difference is whether it is loose somewhere
## useful.

func resolve(_ctx: SimContext, _pid: int) -> TouchResult:
	push_error("FirstTouchResolver.resolve is abstract")
	return TouchResult.new()

static func control_radius(cfg: SimConfig) -> float:
	return cfg.f("touch.control_radius")

class_name HeaderResolver
extends RefCounted

## L2 3.8. Contact volume roughly 1.7-2.5 m depending on jump. Mistimed jumps
## produce weak contacts, not misses — the ball still goes somewhere.

func resolve(_ctx: SimContext, _pid: int, _attacking: bool) -> KickImpulse:
	push_error("HeaderResolver.resolve is abstract")
	return KickImpulse.none()

static func in_head_volume(p: PlayerState, b: BallState, cfg: SimConfig) -> bool:
	var lo: float = cfg.f("header.reach_low")
	var hi: float = cfg.f("header.reach_high") + p.head_height
	return b.pos.y >= lo and b.pos.y <= hi

## Where a header is aimed: at goal when attacking, away and high when defending.
static func aim_point(ctx: SimContext, p: PlayerState, attacking: bool) -> Vector3:
	if attacking:
		return Pitch.goal_centre(1 - p.team) + Vector3(0.0, -0.6, 0.0)
	var away := Pitch.attack_dir(p.team)
	return Vector3(clampf(p.pos.x + away * 30.0, 2.0, Pitch.LENGTH - 2.0), 3.0,
		clampf(p.pos.z + (10.0 if p.pos.z < Pitch.HALF_WIDTH else -10.0), 2.0, Pitch.WIDTH - 2.0))

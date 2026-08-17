class_name TackleResolver
extends RefCounted

## L2 4.4. A tackle applies an impulse to the ball and does not transfer
## possession — there is no possession to transfer. Success means DISLODGED, and
## the ball is then loose for whoever reaches it, which is frequently neither
## player. Always emits a ContactRecord; it never judges legality (4.9).

func attempt(_ctx: SimContext, _tackler: int, _carrier: int) -> TackleResult:
	push_error("TackleResolver.attempt is abstract")
	return TackleResult.new()

static func in_range(ctx: SimContext, tackler: int, carrier: int) -> bool:
	var s := ctx.world
	var t: PlayerState = s.players[tackler]
	var c: PlayerState = s.players[carrier]
	var to_ball := Vector3(s.ball.pos.x - t.pos.x, 0.0, s.ball.pos.z - t.pos.z).length()
	var to_man := Vector3(c.pos.x - t.pos.x, 0.0, c.pos.z - t.pos.z).length()
	var rng: float = ctx.cfg.f("contest.tackle_range")
	return to_ball < rng + 0.4 or to_man < rng

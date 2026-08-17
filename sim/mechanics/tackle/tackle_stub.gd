class_name TackleStub
extends TackleResolver

## L2 2.5: weighted coin flip; the winner receives an impulse toward them, the
## loser's momentum is unaffected. No physical contact model.

func attempt(ctx: SimContext, tackler: int, carrier: int) -> TackleResult:
	var cfg := ctx.cfg
	var s := ctx.world
	var t: PlayerState = s.players[tackler]
	var c: PlayerState = s.players[carrier]
	var res := TackleResult.new()
	var won := ctx.rng.chance(RngBank.Stream.TACKLE, cfg.f("stub.tackle_win"))
	var dir := Vector3(t.pos.x - s.ball.pos.x, 0.0, t.pos.z - s.ball.pos.z)
	if dir.length() < 0.05:
		dir = t.facing_vec()
	dir = dir.normalized()
	res.made_contact_with_ball = true
	res.dislodged = won
	if won:
		res.ball_vel = -dir * 5.0 + Vector3(0.0, 0.6, 0.0)
	else:
		res.ball_vel = s.ball.vel * 0.85
	res.record = ContactRecord.make(tackler, carrier, won,
		(t.vel - c.vel).length(), _approach_angle(t, c), s.ball.pos, s.tick)
	return res

static func _approach_angle(t: PlayerState, c: PlayerState) -> float:
	var to_t := Vector3(t.pos.x - c.pos.x, 0.0, t.pos.z - c.pos.z)
	if to_t.length() < 0.01:
		return 0.0
	return absf(wrapf(atan2(to_t.z, to_t.x) - c.facing, -PI, PI))

class_name GroundDuelReal
extends GroundDuelResolver

## Whoever gets a foot to the ball first wins it; strength breaks near-ties by
## displacing the weaker player off the contact.

func resolve(ctx: SimContext, a: int, b: int) -> int:
	var s := ctx.world
	var pa: PlayerState = s.players[a]
	var pb: PlayerState = s.players[b]
	var ta := Reach.time_to_point_cached(a, s.ball.pos) - 0.06 * pa.attr01(Attributes.A.STRENGTH)
	var tb := Reach.time_to_point_cached(b, s.ball.pos) - 0.06 * pb.attr01(Attributes.A.STRENGTH)
	ta -= 0.05 * StrikeWindow.quality(pa, ctx.cfg)
	tb -= 0.05 * StrikeWindow.quality(pb, ctx.cfg)
	if absf(ta - tb) < 1e-6:
		return mini(a, b)
	return a if ta < tb else b

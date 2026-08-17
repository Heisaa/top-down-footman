class_name InterceptionStub
extends InterceptionResolver

## L2 2.5: coin flip on whether the intersecting player actually makes contact.

func allows_contact(ctx: SimContext, pid: int) -> bool:
	var p: PlayerState = ctx.world.players[pid]
	if p.intent == PlayerState.Intent.RECEIVE or p.intent == PlayerState.Intent.KICK \
			or p.intent == PlayerState.Intent.DRIBBLE or p.intent == PlayerState.Intent.RESTART_TAKE:
		return true
	return ctx.rng.chance(RngBank.Stream.INTERCEPTION, ctx.cfg.f("stub.intercept_contact"))

func reaction_lead(_ctx: SimContext, _pid: int) -> float:
	return 0.0

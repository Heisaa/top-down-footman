class_name InterceptionReal
extends InterceptionResolver

## Contact is geometry, so it always happens. anticipation shifts WHEN a defender
## starts moving, not whether the geometry works — which keeps the attribute
## honest and the turnover rate emergent rather than tuned.

func allows_contact(_ctx: SimContext, _pid: int) -> bool:
	return true

func reaction_lead(ctx: SimContext, pid: int) -> float:
	var p: PlayerState = ctx.world.players[pid]
	return ctx.cfg.f("contest.anticipation_lead") * p.attr01(Attributes.A.ANTICIPATION)

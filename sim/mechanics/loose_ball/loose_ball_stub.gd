class_name LooseBallStub
extends LooseBallResolver

## Stub: pursue if I am my team's nearest. Crowds form; that is expected here.

func commit(ctx: SimContext, pid: int) -> bool:
	var s := ctx.world
	var me := Reach.time_to_point_cached(pid, s.ball.pos)
	for i in s.active_ids:
		if i == pid or s.players[i].team != s.players[pid].team:
			continue
		if s.players[i].is_gk and not LooseBallResolver.keeper_claims(s, s.players[i].team):
			continue
		if Reach.time_to_point_cached(i, s.ball.pos) < me:
			return false
	return true

class_name LooseBallReal
extends LooseBallResolver

## Commitment is a function of my Reach estimate relative to the best teammate's
## and the best opponent's, plus work_rate and anticipation. A player who is
## clearly second favourite on their own team shapes instead of converging —
## without that, every loose ball draws a crowd, which is the visual signature of
## the pinball failure mode.

func commit(ctx: SimContext, pid: int) -> bool:
	var s := ctx.world
	var cfg := ctx.cfg
	var p: PlayerState = s.players[pid]
	var me := Reach.time_to_point_cached(pid, s.ball.pos)
	me -= cfg.f("contest.anticipation_lead") * p.attr01(Attributes.A.ANTICIPATION)
	var best_mate := 1e9
	var best_opp := 1e9
	for i in s.active_ids:
		if i == pid:
			continue
		# a keeper only counts as a claimant inside their own area, otherwise the
		# outfield players all defer to someone who is never coming
		if s.players[i].is_gk and not LooseBallResolver.keeper_claims(s, s.players[i].team):
			continue
		var t := Reach.time_to_point_cached(i, s.ball.pos)
		if s.players[i].team == p.team:
			best_mate = minf(best_mate, t)
		else:
			best_opp = minf(best_opp, t)
	var margin: float = cfg.f("contest.commit_margin") * (1.4 - 0.8 * p.attr01(Attributes.A.WORK_RATE))
	if me <= best_mate + 0.02:
		return true
	# a hard-working player still goes if the opponent would otherwise arrive free
	if best_opp < best_mate and me < best_mate + margin:
		return true
	return false

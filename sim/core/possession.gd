class_name Possession
extends RefCounted

## INVARIANT 1: possession is a DERIVED READ-ONLY QUERY — last deliberate toucher
## plus reachability. Nothing here may write to the world; nothing may store the
## result as authority over the ball.

## The player most likely to get to the ball first, or -1.
static func favourite(s: WorldState, cfg: SimConfig) -> int:
	var best := -1
	var best_t := 1e9
	for i in s.active_ids:
		var t := Reach.time_to_point_cached(i, s.ball.pos)
		if t < best_t - 1e-6 or (absf(t - best_t) <= 1e-6 and i < best):
			best_t = t
			best = i
	return best

static func time_to_ball(s: WorldState, pid: int) -> float:
	return Reach.time_to_point_cached(pid, s.ball.pos)

## Best time-to-ball for each team, as [team0, team1].
static func team_times(s: WorldState) -> Array:
	var t0 := 1e9
	var t1 := 1e9
	for i in s.active_ids:
		var t := Reach.time_to_point_cached(i, s.ball.pos)
		if s.players[i].team == 0:
			t0 = minf(t0, t)
		else:
			t1 = minf(t1, t)
	return [t0, t1]

## Derived possession: whoever last deliberately touched it keeps it while nobody
## else is clearly favourite; otherwise the clear favourite's team.
static func team_in_possession(s: WorldState, cfg: SimConfig) -> int:
	var times := team_times(s)
	var t0: float = times[0]
	var t1: float = times[1]
	var margin: float = cfg.f("contest.commit_margin")
	if t0 + margin < t1:
		return 0
	if t1 + margin < t0:
		return 1
	var last := s.ball.last_deliberate_toucher
	if last >= 0:
		return s.players[last].team
	return -1

## True when the ball is genuinely loose: nobody has it under control.
static func is_loose(s: WorldState, cfg: SimConfig) -> bool:
	var f := favourite(s, cfg)
	if f < 0:
		return true
	if s.ball.last_deliberate_toucher == f and Reach.time_to_point_cached(f, s.ball.pos) < 0.35:
		return false
	return true

class_name Coordination
extends RefCounted

## L3 6.1.3 — everything one player's decision reads that another player's
## decision writes, rebuilt on a FIXED tick phase before anybody decides.
##
## This file exists because the alternative is a determinism bug that only shows
## up under paired comparison: a claim resolved in arrival order, or a press
## designation that depends on which of two players happened to decide first,
## produces a different match every time the decision order shifts by a tick.
##
## Phases:
##   tick % 60 == 0   marking assignment (6.7.2) and the channel claim reset (6.6.5)
##   tick % 6  == 0   the threat list (6.6.2) and the press designation (6.7.3)
##
## Marking is slower on purpose: an assignment that churns every decision tick
## makes `defender_displacement` (6.6.2) noise, since the decoy term is measured
## against who is marking whom.

const ASSIGN_PERIOD := 60

static func rebuild(ctx: SimContext) -> void:
	var s := ctx.world
	if s.tick % ASSIGN_PERIOD == 0:
		_rebuild_marking(ctx)
		ctx.claims.reset()
	if s.tick % SimConfig.DECISION_PERIOD == 0:
		Threat.rebuild(ctx)
		_designate_pressers(ctx)

static func _rebuild_marking(ctx: SimContext) -> void:
	for team in [0, 1]:
		var a := Assignment.rebuild(ctx.world, team)
		for i in range(WorldState.PLAYER_COUNT):
			if a[i] >= 0:
				ctx.mark_of[i] = a[i]
			elif ctx.world.players[i].team == team:
				ctx.mark_of[i] = -1

## 6.7.3: one presser per defending team, above the trigger threshold, chosen by
## lowest Reach time to the carrier with ties by ascending id. Everyone else takes
## a cover position — which is what stops the whole team converging on the ball.
static func _designate_pressers(ctx: SimContext) -> void:
	ctx.presser[0] = -1
	ctx.presser[1] = -1
	var s := ctx.world
	var carrier := ctx.threat_carrier
	if carrier < 0:
		return
	var c: PlayerState = s.players[carrier]
	var defending := 1 - c.team
	var cfg := ctx.cfg
	var press_distance := cfg.f("ai.press_distance")
	var best := -1
	var best_t := INF
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		if p.team != defending or p.is_gk:
			continue
		if trigger(ctx, p, c, press_distance) < cfg.f("ai.press_trigger"):
			continue
		var t := Reach.time_to_point_cached(i, c.pos)
		# strict less-than, so an equal time leaves the lower id in place
		if t < best_t:
			best_t = t
			best = i
	ctx.presser[defending] = best

## 6.7.3's trigger score. `lanes_covered_by_teammates` is read off the threat list
## rather than recomputed: a carrier whose options are already covered is a
## carrier worth pressing, and that is exactly what a low total threat means.
static func trigger(ctx: SimContext, p: PlayerState, c: PlayerState, press_distance: float) -> float:
	var d := Vector3(c.pos.x - p.pos.x, 0.0, c.pos.z - p.pos.z).length()
	var w_d := 1.0 - clampf(d / maxf(press_distance, 0.1), 0.0, 1.0)
	# facing their own goal: the classic trigger, a carrier who cannot see forward
	var own_goal_dir := -Pitch.attack_dir(c.team)
	var facing_own := clampf(c.facing_vec().x * own_goal_dir, 0.0, 1.0)
	var covered := 1.0 - clampf(total_threat(ctx, c.team) / 0.30, 0.0, 1.0)
	return 0.55 * w_d + 0.25 * facing_own + 0.20 * covered

static func total_threat(ctx: SimContext, team: int) -> float:
	var acc := 0.0
	for i in ctx.world.active_ids:
		if ctx.world.players[i].team == team:
			acc += ctx.threat[i]
	return acc

## Which defender is marking `pid`, or -1. Read by the attacking side's decoy term
## (6.6.2), which is why the assignment has to be stable for a second.
static func marker_of(ctx: SimContext, pid: int) -> int:
	for i in ctx.world.active_ids:
		if ctx.mark_of[i] == pid:
			return i
	return -1

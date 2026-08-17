class_name GkHandsStub
extends GkHandsResolver

## L2 2.5: sample save probability from a distance surface; on a save apply a
## stopping or parrying impulse. Parries happen ~25% of the time so rebounds
## exist in the reference distribution rather than appearing later as a shock.

func resolve(ctx: SimContext, gk: int) -> GkResult:
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[gk]
	var b := ctx.world.ball
	var r := ctx.rng.stream(RngBank.Stream.GK)
	var dist := Pitch.dist_to_goal(b.pos, p.team)
	var save_p: float = clampf(cfg.f("stub.gk_save_base") + cfg.f("stub.gk_save_per_m") * dist, 0.0, 0.97)
	if r.randf() > save_p:
		return GkResult.make(GkResult.Action.MISS, b.vel)
	if r.randf() < cfg.f("stub.gk_parry_frac"):
		var side := 1.0 if r.randf() < 0.5 else -1.0
		var away := Vector3(Pitch.attack_dir(p.team), 0.0, side * 1.2).normalized()
		return GkResult.make(GkResult.Action.PARRY, away * clampf(b.vel.length() * 0.45, 3.0, 14.0))
	return GkResult.make(GkResult.Action.HOLD, Vector3.ZERO)

func pre_tick(ctx: SimContext, gk: int) -> void:
	# The stub keeper's save rate is set by two things: how much of the goal it
	# covers, and the save surface once the ball reaches it. Coverage grows with
	# the distance the shot is struck from, which is the stub's stand-in for
	# reaction time — it is calibrated (2.9), not derived.
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[gk]
	var b := ctx.world.ball
	# Coverage is a function of TIME, not distance to goal: what a keeper can get
	# to is set by how long the ball is in the air, minus their reaction. Distance
	# to goal is the wrong axis — it shrinks as the ball arrives, which made a
	# 25 m shot easier to score than a 6 m one.
	var to_gk_v := Vector3(p.pos.x - b.pos.x, 0.0, p.pos.z - b.pos.z)
	var to_gk := to_gk_v.length()
	var speed := b.vel.length()
	# a dive is a response to a struck ball, not a standing invitation
	if speed < 4.0 or to_gk < 0.2 or b.vel.normalized().dot(to_gk_v / to_gk) < 0.2:
		p.reach_bonus = maxf(cfg.f("stub.gk_set_reach") * cfg.gk_coverage_mult,
			p.reach_bonus - 6.0 * SimConfig.DT)
		return
	var available: float = to_gk / speed - cfg.f("stub.gk_reaction")
	var estimate: float = clampf(cfg.f("stub.gk_dive_rate") * available,
		cfg.f("stub.gk_set_reach") * cfg.gk_coverage_mult, 4.0)
	# A dive is COMMITTED: once the keeper has launched, the reach does not shrink
	# as the ball closes. Recomputing it every tick from the remaining distance is
	# how a keeper ends up with a 25 cm reach at the moment of contact.
	p.reach_bonus = maxf(p.reach_bonus, estimate * cfg.gk_coverage_mult)

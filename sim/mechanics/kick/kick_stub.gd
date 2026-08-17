class_name KickStub
extends KickResolver

## L2 2.3 — outcome first, then solve for the impulse that realises it.
##
## No body orientation, no windup, no pressure term, flat nominal skill: the point
## of the stub is that the target rate is an INPUT, which is what makes the frozen
## stub run a trustworthy reference (2.9).

func resolve(ctx: SimContext, kicker: int, intent: KickIntent) -> KickImpulse:
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[kicker]
	var from := ctx.world.ball.pos
	if intent.kind == KickIntent.Kind.SHOT:
		return _shot(ctx, p, from, intent)
	return _pass(ctx, p, from, intent)

func _pass(ctx: SimContext, p: PlayerState, from: Vector3, intent: KickIntent) -> KickImpulse:
	var cfg := ctx.cfg
	var r := ctx.rng.stream(RngBank.Stream.KICK_ERROR)
	var dist := Vector2(intent.target.x - from.x, intent.target.z - from.z).length()
	# sample where the ball ENDS UP: 2-D Gaussian about the target, sigma scaled
	# by distance only (flat nominal skill).
	var sigma: float = cfg.f("stub.pass_sigma_base") + cfg.f("stub.pass_sigma_per_m") * dist
	var landing := Vector3(
		intent.target.x + r.randfn(0.0, sigma),
		intent.target.y,
		intent.target.z + r.randfn(0.0, sigma))
	landing = Pitch.clamp_to_pitch(landing, -3.0)
	var v: Vector3
	if intent.lofted or intent.kind == KickIntent.Kind.CROSS or intent.kind == KickIntent.Kind.CLEAR:
		v = Ballistics.lofted_launch(from, landing, KickResolver.hang_time(dist), cfg)
	else:
		v = Ballistics.ground_launch(from, landing,
			KickResolver.arrival_speed(intent, dist) * intent.pace, cfg)
	return KickImpulse.make(v, Vector3.ZERO, 1.0, false)

func _shot(ctx: SimContext, p: PlayerState, from: Vector3, intent: KickIntent) -> KickImpulse:
	var cfg := ctx.cfg
	var r := ctx.rng.stream(RngBank.Stream.KICK_ERROR)
	var defending := 1 - p.team
	var dist := Pitch.dist_to_goal(from, defending)
	# on-target rate falls with distance; the resulting conversion is checked
	# against the xG surface during the 2.9 calibration pass.
	var t := clampf((dist - 6.0) / 24.0, 0.0, 1.0)
	var on_target_p: float = lerpf(cfg.f("stub.shot_on_target_close"), cfg.f("stub.shot_on_target_far"), t)
	var gx := Pitch.goal_line_x(defending)
	var aim: Vector3
	if r.randf() < on_target_p:
		# aim inside the mouth, biased away from the middle
		var side := 1.0 if r.randf() < 0.5 else -1.0
		var lateral := side * absf(r.randfn(0.0, 0.45)) * Pitch.GOAL_HALF
		lateral = clampf(lateral, -Pitch.GOAL_HALF + 0.25, Pitch.GOAL_HALF - 0.25)
		var h := clampf(absf(r.randfn(0.0, 0.9)), 0.1, Pitch.GOAL_HEIGHT - 0.2)
		aim = Vector3(gx, h, Pitch.HALF_WIDTH + lateral)
	else:
		var spread: float = deg_to_rad(cfg.f("stub.shot_spread_deg"))
		var miss := r.randfn(0.0, 1.0)
		var lateral2 := (Pitch.GOAL_HALF + 0.6 + absf(miss) * 2.2) * signf(miss)
		var h2 := maxf(0.2, r.randfn(1.4, 1.6))
		aim = Vector3(gx, h2, Pitch.HALF_WIDTH + lateral2)
	var speed := clampf(20.0 + dist * 0.25 + r.randfn(0.0, 1.5), 14.0, cfg.f("kick.max_speed"))
	var v := Ballistics.aimed_launch(from, aim, speed, cfg)
	return KickImpulse.make(v, Vector3.ZERO, 1.0, false)

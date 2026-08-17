class_name KickPhysical
extends KickResolver

## L2 3.5. Direction and power error are Gaussian, with sigma built from
## INDEPENDENT contributions rather than one skill multiplier:
##   strike quality (3.4), body orientation, weak foot, ball speed and height at
##   contact, and nearest-opponent pressure.
## Because error sources are additive in variance, a well-set-up strike by a good
## player is accurate and an improvised one under pressure is wild, with no
## explicit branching.

func resolve(ctx: SimContext, kicker: int, intent: KickIntent) -> KickImpulse:
	var cfg := ctx.cfg
	var s := ctx.world
	var p: PlayerState = s.players[kicker]
	var b := s.ball
	var from := b.pos
	var flat := Vector2(intent.target.x - from.x, intent.target.z - from.z)
	var dist := flat.length()
	if dist < 0.3:
		return KickImpulse.none()

	var quality := StrikeWindow.quality_for_ball(p, b, cfg)
	var skill := KickResolver.skill_attr(intent, dist)
	var skill01 := p.attr01(skill)
	var skill_mult := cfg.f("kick.skill_span") - (cfg.f("kick.skill_span") - 0.6) * skill01

	# --- independent error sources, combined in variance ---
	var intended_dir := Vector3(flat.x / dist, 0.0, flat.y / dist)
	var facing := p.facing_vec()
	var orient_err := clampf((1.0 - facing.dot(intended_dir)) * 0.5, 0.0, 1.0)
	var press := Pressure.on(kicker)
	var press_term: float = press * (1.25 - 0.5 * p.attr01(Attributes.A.COMPOSURE))
	var ball_speed_term := clampf(b.vel.length() / 20.0, 0.0, 1.0)
	var height_term := clampf((b.pos.y - 0.25) / 1.2, 0.0, 1.0)
	# weak foot: the ball on the player's weak side is struck less cleanly
	var side := signf(facing.cross(Vector3(b.pos.x - p.pos.x, 0.0, b.pos.z - p.pos.z)).y)
	var weak := 1.0 if side < 0.0 else 0.0
	var weak_term: float = weak * (1.0 - p.attr01(Attributes.A.WEAK_FOOT))

	var var_deg := 0.0
	var_deg += pow(cfg.f("kick.sigma_base_deg"), 2.0)
	var_deg += pow(cfg.f("kick.sigma_quality_deg") * (1.0 - quality), 2.0)
	var_deg += pow(cfg.f("kick.sigma_orientation_deg") * orient_err, 2.0)
	var_deg += pow(cfg.f("kick.sigma_pressure_deg") * press_term, 2.0)
	var_deg += pow(cfg.f("kick.sigma_ballspeed_deg") * ball_speed_term, 2.0)
	var_deg += pow(cfg.f("kick.sigma_height_deg") * height_term, 2.0)
	var_deg += pow(cfg.f("kick.weak_foot_penalty_deg") * weak_term, 2.0)
	if intent.is_shot():
		# distance is its own error source on a shot: the technique that puts a
		# 6 m finish on target is not the technique that puts a 25 m drive there
		var_deg += pow(cfg.f("kick.sigma_shot_per_m") * maxf(0.0, dist - 10.0), 2.0)
	var sigma_deg := sqrt(var_deg) * skill_mult * (0.85 + 0.30 * intent.urgency)
	if intent.is_shot():
		# item 9's conversion inflation, applied in one named place (see SimConfig)
		sigma_deg *= cfg.shot_accuracy_mult

	var r := ctx.rng.stream(RngBank.Stream.KICK_ERROR)
	var yaw_err := deg_to_rad(r.randfn(0.0, sigma_deg))
	var pitch_err := deg_to_rad(r.randfn(0.0, sigma_deg * 0.45))
	var power_err := 1.0 + r.randfn(0.0, cfg.f("kick.power_sigma") * skill_mult)

	# --- intended launch, then perturb it ---
	var power := 17.0 + 11.0 * p.attr01(skill) + 3.0 * p.attr01(Attributes.A.STRENGTH)
	var v := KickResolver.intended_launch(ctx, from, intent, power)
	if v.length() < 0.1:
		return KickImpulse.none()
	v = v.rotated(Vector3.UP, yaw_err)
	var axis := Vector3.UP.cross(v.normalized())
	if axis.length() > 0.001:
		v = v.rotated(axis.normalized(), pitch_err)
	v *= clampf(power_err, 0.55, 1.45)

	# a scuffed contact loses most of its pace as well as its accuracy
	var scuffed := quality <= cfg.f("strike.scuff_quality") + 0.02
	if scuffed:
		v *= 0.55

	# achievable speed is bounded by the player, not by the solver
	var cap: float = cfg.f("kick.max_speed") * (0.80 + 0.25 * p.attr01(Attributes.A.STRENGTH))
	if v.length() > cap:
		v = v.normalized() * cap

	# curve: sidespin the player deliberately imparts, scaled by the attribute
	var curve_amt := 0.0
	if intent.lofted or intent.kind == KickIntent.Kind.CROSS or intent.kind == KickIntent.Kind.SHOT:
		curve_amt = r.randfn(0.0, 0.35) * p.attr01(Attributes.A.CURVE)
	var spin := Ballistics.curve_spin(v, curve_amt, cfg)
	# backspin on a lofted ball, topspin on a driven one, both for free
	spin += axis.normalized() * (-8.0 if intent.lofted else 4.0) if axis.length() > 0.001 else Vector3.ZERO

	return KickImpulse.make(v, spin, quality, scuffed)

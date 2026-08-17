class_name HeaderPhysical
extends HeaderResolver

## L2 3.8. Redirection restitution ~0.5 plus a power term from jumping, strength
## and closing speed. heading sets both power and directional error.

func resolve(ctx: SimContext, pid: int, attacking: bool) -> KickImpulse:
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[pid]
	var b := ctx.world.ball
	var r := ctx.rng.stream(RngBank.Stream.HEADER)

	var heading := p.attr01(Attributes.A.HEADING)
	var power_attr := 0.5 * p.attr01(Attributes.A.JUMPING) + 0.5 * p.attr01(Attributes.A.STRENGTH)
	var aim := HeaderResolver.aim_point(ctx, p, attacking)

	# timing: contact near the top of the jump is clean, early or late is weak
	var timing := 1.0
	if p.jump_t > 0.0:
		timing = clampf(1.0 - absf(p.jump_vy) / 3.2, 0.25, 1.0)
	else:
		timing = 0.55    # standing header

	var closing := maxf(0.0, -b.vel.normalized().dot((aim - b.pos).normalized())) * b.vel.length()
	var speed: float = cfg.f("header.restitution") * closing \
		+ cfg.f("header.power_base") + cfg.f("header.power_span") * power_attr
	speed *= timing
	speed = clampf(speed, 2.0, 26.0)

	var v := Ballistics.aimed_launch(b.pos, aim, speed, cfg)
	var err: float = cfg.f("header.error_deg") * (1.35 - heading) / timing
	v = v.rotated(Vector3.UP, deg_to_rad(r.randfn(0.0, err)))
	var axis := Vector3.UP.cross(v.normalized())
	if axis.length() > 0.001:
		v = v.rotated(axis.normalized(), deg_to_rad(r.randfn(0.0, err * 0.6)))
	return KickImpulse.make(v, Vector3.ZERO, timing, timing < 0.45)

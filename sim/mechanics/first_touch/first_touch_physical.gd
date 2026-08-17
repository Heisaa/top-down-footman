class_name FirstTouchPhysical
extends FirstTouchResolver

## L2 3.6. A good touch kills pace and leaves the ball inside the control radius
## in the direction the player is already moving; a poor one leaves it 3 m away
## with the defender favourite. Aerial and bouncing receptions are strictly
## harder — the height term dominates, because that is where real turnovers
## come from.

func resolve(ctx: SimContext, pid: int) -> TouchResult:
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[pid]
	var b := ctx.world.ball
	var r := ctx.rng.stream(RngBank.Stream.FIRST_TOUCH)
	var out := TouchResult.new()

	var skill := p.attr01(Attributes.A.FIRST_TOUCH)
	var quality := StrikeWindow.quality_for_ball(p, b, cfg)
	var incoming := b.vel.length()
	var height := clampf((b.pos.y - 0.2) / 1.3, 0.0, 1.0)
	var press := Pressure.on(pid)

	# angle between the ball's approach and the receiver's motion: a ball running
	# across the body is harder to kill than one played into stride.
	var move_dir := p.vel.normalized() if p.vel.length() > 0.8 else p.facing_vec()
	var app := b.vel.normalized() if incoming > 0.2 else -move_dir
	var cross_body := clampf((1.0 + app.dot(move_dir)) * 0.5, 0.0, 1.0)

	var difficulty := clampf(
		0.30 * clampf(incoming / 18.0, 0.0, 1.0)
		+ cfg.f("touch.height_penalty") * height
		+ 0.25 * cross_body
		+ 0.55 * press
		+ 0.30 * (1.0 - quality), 0.0, 1.6)

	var efficiency := clampf(skill * 1.15 - difficulty * 0.85, 0.0, 1.0)
	var damp: float = lerpf(cfg.f("touch.damp_worst"), cfg.f("touch.damp_best"), efficiency)
	damp *= clampf(1.0 + r.randfn(0.0, 0.18), 0.5, 1.8)

	var err_deg: float = cfg.f("touch.error_deg") * (1.0 - efficiency)
	var yaw := deg_to_rad(r.randfn(0.0, err_deg))
	var dir := move_dir.rotated(Vector3.UP, yaw)

	var speed := incoming * clampf(damp, 0.05, 1.0)
	# A ball that is barely moving is not cushioned, it is knocked: a player
	# taking possession of a near-stationary ball pushes it into space. Without
	# this the ball dies at the feet of whoever last touched it and the scramble
	# never resolves.
	if incoming < 2.5:
		speed = maxf(speed, lerpf(1.1, 3.4, efficiency))
	out.vel = dir * speed
	out.vel.y = maxf(0.0, b.vel.y * 0.15 * (1.0 - efficiency))
	out.spin = b.spin * 0.2
	out.quality = efficiency
	# retained if the ball will still be inside the control radius a moment later
	out.retained = speed * 0.45 < FirstTouchResolver.control_radius(cfg)
	return out

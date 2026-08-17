class_name Locomotion
extends RefCounted

## L2 3.3. Real from tick zero — there is no meaningful stub (2.1).
##
## The lateral-acceleration cap is the constraint that shapes everything
## downstream: players must slow to turn sharply, which is what makes chases and
## recoveries look like football rather than like RTS units.

static func top_speed(p: PlayerState, cfg: SimConfig) -> float:
	return cfg.top_lo + (cfg.top_hi - cfg.top_lo) * p.attr01(Attributes.A.TOP_SPEED)

static func accel_max(p: PlayerState, cfg: SimConfig) -> float:
	return cfg.loco_accel_max * (0.70 + 0.60 * p.attr01(Attributes.A.ACCELERATION))

static func step_all(ctx: SimContext) -> void:
	var s := ctx.world
	for i in s.active_ids:
		step_player(ctx, s.players[i])

static func step_player(ctx: SimContext, p: PlayerState) -> void:
	var cfg := ctx.cfg
	var dt := SimConfig.DT
	var vmax := top_speed(p, cfg) * clampf(p.move_speed_frac, 0.0, 1.0)
	var amax := accel_max(p, cfg)
	var lat_cap := cfg.lat_cap

	var vmax_full := top_speed(p, cfg)
	var to := Vector3(p.move_target.x - p.pos.x, 0.0, p.move_target.z - p.pos.z)
	var dist := to.length()
	var desired := Vector3.ZERO
	if dist > 0.02:
		var dir := to / dist
		var want := vmax
		# Arrive without overshooting — but only when the target is a POSITION.
		# A player chasing the ball runs through it; braking to arrive at where the
		# ball was is how a chaser never catches a ball rolling away at 3 m/s.
		if _is_positional(p.intent):
			var stop_d := (p.speed() * p.speed()) / (2.0 * cfg.loco_decel)
			if dist < stop_d + 0.25:
				want = minf(want, sqrt(maxf(dist, 0.0) * 2.0 * cfg.loco_decel))
		# backpedalling and shuffling are slower than running forward
		var fv := p.facing_vec()
		var align := fv.dot(dir)
		if align < -0.3:
			want *= cfg.backpedal_frac
		elif align < 0.5:
			want *= cfg.lateral_frac
		desired = dir * want

	var dv := desired - p.vel
	if dv.length() > 0.0001:
		var v := p.vel
		var sp := v.length()
		var long_dir := (v / sp) if sp > 0.2 else (dv.normalized())
		var dv_long := long_dir * dv.dot(long_dir)
		var dv_lat := dv - dv_long
		# longitudinal: accelerate on the speed-dependent curve, brake harder
		var along := dv.dot(long_dir)
		var max_long := (amax * maxf(0.0, 1.0 - sp / maxf(vmax_full, 0.1))) if along > 0.0 else cfg.loco_decel
		var lim_long := max_long * dt
		if dv_long.length() > lim_long:
			dv_long = dv_long.normalized() * lim_long
		# lateral: hard cap — this is the turning radius
		var lim_lat := lat_cap * dt * (0.75 + 0.5 * p.attr01(Attributes.A.AGILITY))
		if dv_lat.length() > lim_lat:
			dv_lat = dv_lat.normalized() * lim_lat
		p.vel += dv_long + dv_lat

	if p.vel.length() > vmax_full:
		p.vel = p.vel.normalized() * vmax_full

	p.pos += p.vel * dt
	p.pos = Vector3(clampf(p.pos.x, -4.0, Pitch.LENGTH + 4.0), p.pos.y,
		clampf(p.pos.z, -4.0, Pitch.WIDTH + 4.0))

	# facing follows movement, at an agility-scaled turn rate
	if p.vel.length() > 0.4:
		var want_face := atan2(p.vel.z, p.vel.x)
		var turn_rate := (5.0 + 5.0 * p.attr01(Attributes.A.AGILITY)) * dt
		p.facing = _approach_angle(p.facing, want_face, turn_rate)
	elif dist > 0.5:
		var want_face2 := atan2(to.z, to.x)
		p.facing = _approach_angle(p.facing, want_face2, 4.0 * dt)

	_advance_stride(p, cfg, dt)
	_advance_jump(p, cfg, dt)

	if p.touch_lockout > 0:
		p.touch_lockout -= 1
	if p.challenge_cooldown > 0:
		p.challenge_cooldown -= 1

static func _is_positional(intent: int) -> bool:
	match intent:
		PlayerState.Intent.SUPPORT, PlayerState.Intent.MARK, PlayerState.Intent.IDLE, \
		PlayerState.Intent.RESTART_WAIT, PlayerState.Intent.RESTART_TAKE:
			return true
		_:
			return false

static func _advance_stride(p: PlayerState, cfg: SimConfig, dt: float) -> void:
	var period := StrikeWindow.stride_period(p, cfg)
	p.stride_phase = fmod(p.stride_phase + dt / maxf(period, 0.05), 1.0)

static func _advance_jump(p: PlayerState, cfg: SimConfig, dt: float) -> void:
	if p.jump_t <= 0.0:
		p.head_height = 0.0
		return
	p.jump_t -= dt
	p.jump_vy -= cfg.gravity * dt
	p.head_height = maxf(0.0, p.head_height + p.jump_vy * dt)
	if p.head_height <= 0.0 or p.jump_t <= 0.0:
		p.jump_t = 0.0
		p.head_height = 0.0
		p.jump_vy = 0.0

## Jump initiation — used by the header mechanic (3.8) and aerial duels (4.6).
static func begin_jump(p: PlayerState, cfg: SimConfig) -> void:
	if p.jump_t > 0.0:
		return
	var power := 2.6 + 1.6 * p.attr01(Attributes.A.JUMPING)
	p.jump_vy = power
	p.jump_t = 2.0 * power / cfg.gravity
	p.head_height = 0.01

static func _approach_angle(from: float, to: float, max_delta: float) -> float:
	var d := wrapf(to - from, -PI, PI)
	if absf(d) <= max_delta:
		return wrapf(to, -PI, PI)
	return wrapf(from + signf(d) * max_delta, -PI, PI)

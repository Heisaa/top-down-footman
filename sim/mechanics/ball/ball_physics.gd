class_name BallPhysics
extends RefCounted

## L2 3.1 / 3.2. Real from tick zero: there is no stub for the ball (2.1).
##
## INVARIANT 1: this file (and the restart placement helper below) is the ONLY
## place that writes ball.pos. Everything else influences the ball through
## impulses applied at contact.
## INVARIANT 7: the constants here are real, and are never tuned to hit a match
## statistic.

const MAX_CONTACTS_PER_SUBSTEP := 3

# --- free-flight integration -------------------------------------------------

## One free integration step, no player collision. Shared by the live integrator
## and by prediction (Reach.can_intercept, ballistics), so prediction and reality
## cannot drift apart (L2 4.1).
static func predict_step(pos: Vector3, vel: Vector3, spin: Vector3, dt: float,
		cfg: SimConfig) -> Array:
	var r := cfg.ball_radius
	var m := cfg.ball_mass
	var g := cfg.gravity
	var grounded := pos.y <= r + 0.002

	if grounded and absf(vel.y) < 0.35:
		# --- rolling / skidding on grass ---
		var vh := Vector3(vel.x, 0.0, vel.z)
		var sp := vh.length()
		if sp < 0.02:
			return [Vector3(pos.x, r, pos.z), Vector3.ZERO, spin * 0.9]
		var dir := vh / sp
		var axis := Vector3.UP.cross(dir)          # rolling axis
		var surf := spin.dot(axis) * r             # surface speed from spin
		var slip := sp - surf
		var new_sp := sp
		var new_spin := spin
		if absf(slip) > 0.05:
			# skidding: sliding friction decelerates the ball and spins it up
			var mu := cfg.fric_ground
			var a := mu * g * signf(slip)
			new_sp = sp - a * dt
			var alpha := 2.5 * mu * g / r * signf(slip)
			new_spin = spin + axis * alpha * dt
		else:
			# rolling: only rolling resistance
			var crr := cfg.roll_res
			new_sp = sp - crr * g * dt
			new_spin = axis * (maxf(new_sp, 0.0) / r) + Vector3.UP * spin.y * 0.98
		new_sp = maxf(new_sp, 0.0)
		var nv := dir * new_sp
		var npos := pos + nv * dt
		npos.y = r
		return [npos, nv, new_spin]

	# --- airborne: gravity + drag + Magnus ---
	var speed := vel.length()
	var acc := Vector3(0.0, -g, 0.0)
	if speed > 0.01:
		var rho := cfg.air_density
		var area := cfg.ball_area
		var cd := cfg.ball_cd
		var drag := -0.5 * rho * cd * area * speed / m
		acc += vel * drag
		if spin.length_squared() > 0.001:
			var cl := cfg.ball_cl
			var mag := spin.normalized().cross(vel.normalized())
			acc += mag * (0.5 * rho * cl * area * speed * speed / m)
	var v2 := vel + acc * dt
	var p2 := pos + v2 * dt
	if p2.y < r:
		# --- bounce off grass ---
		var e := cfg.rest_ground
		var mu2 := cfg.fric_ground
		var n := Vector3.UP
		var vn := v2.y
		var contact_vel := Vector3(v2.x, 0.0, v2.z) + spin.cross(n * -r)
		var new_vy := -vn * e
		var jn := (1.0 + e) * absf(vn)
		var slip_sp := contact_vel.length()
		var s2 := spin
		var vh2 := Vector3(v2.x, 0.0, v2.z)
		if slip_sp > 0.01:
			var slip_dir := contact_vel / slip_sp
			var dv_roll := slip_sp * (2.0 / 7.0)
			var dv := minf(dv_roll, mu2 * jn)
			vh2 -= slip_dir * dv
			s2 = spin + n.cross(slip_dir * dv) * (2.5 / r)
		var out_v := Vector3(vh2.x, new_vy, vh2.z)
		var out_p := Vector3(p2.x, r, p2.z)
		return [out_p, out_v, s2]
	return [p2, v2, spin * 0.998]

# --- live integration with contacts ------------------------------------------

## Advances the ball by one base tick (4 x 240 Hz sub-steps), resolving swept
## contacts against player capsules and reporting line crossings to the referee.
static func step_tick(ctx: SimContext) -> void:
	for k in range(SimConfig.SUBSTEPS_PER_TICK):
		if ctx.world.play_state != WorldState.Play.LIVE:
			_substep_dead(ctx, SimConfig.SUB_DT)
		else:
			_substep(ctx, SimConfig.SUB_DT)
			if ctx.dead_ball_pending:
				return

## While the ball is dead it still obeys physics (it rolls to a stop), but line
## crossings are ignored.
static func _substep_dead(ctx: SimContext, dt: float) -> void:
	var b := ctx.world.ball
	var r := BallPhysics.predict_step(b.pos, b.vel, b.spin, dt, ctx.cfg)
	b.pos = r[0]
	b.vel = r[1]
	b.spin = r[2]

static func _substep(ctx: SimContext, dt: float) -> void:
	var s := ctx.world
	var b := s.ball
	var remaining := dt
	var contacts := 0
	while remaining > 1e-6 and contacts <= MAX_CONTACTS_PER_SUBSTEP:
		var r := BallPhysics.predict_step(b.pos, b.vel, b.spin, remaining, ctx.cfg)
		var target_pos: Vector3 = r[0]
		var target_vel: Vector3 = r[1]
		var target_spin: Vector3 = r[2]

		var hit := _earliest_contact(ctx, b.pos, target_pos)
		if hit.is_empty():
			# no player contact: check the line crossing over this segment
			if _check_boundary(ctx, b.pos, target_pos):
				return
			b.pos = target_pos
			b.vel = target_vel
			b.spin = target_spin
			return

		var toi: float = hit["toi"]
		var pid: int = hit["pid"]
		var seg_end: Vector3 = b.pos.lerp(target_pos, toi)
		if _check_boundary(ctx, b.pos, seg_end):
			return
		b.pos = seg_end
		b.vel = b.vel.lerp(target_vel, toi)
		b.spin = b.spin.lerp(target_spin, toi)
		ContactDispatch.resolve(ctx, pid)
		# nudge the ball clear of the body so it cannot re-trigger on the same frame
		var away := Vector3(b.pos.x - s.players[pid].pos.x, 0.0, b.pos.z - s.players[pid].pos.z)
		if away.length() < 0.001:
			away = Vector3(1.0, 0.0, 0.0)
		away = away.normalized()
		b.pos += away * 0.02
		remaining *= (1.0 - toi)
		contacts += 1

## Swept sphere vs upright capsules, ordered by earliest time of impact, then by
## player index (INVARIANT 2 / L2 4.8) — never by iteration order.
static func _earliest_contact(ctx: SimContext, p0: Vector3, p1: Vector3) -> Dictionary:
	var s := ctx.world
	var best_toi := 2.0
	var best_pid := -1
	var rb := ctx.cfg.ball_radius
	var seg := p1 - p0
	for i in s.active_ids:
		var pl: PlayerState = s.players[i]
		if pl.touch_lockout > 0:
			continue
		# broadphase
		if absf(pl.pos.x - p0.x) > 4.0 or absf(pl.pos.z - p0.z) > 4.0:
			continue
		# a goalkeeper's committed dive extends the contact volume (3.9); a player
		# actively going for the ball reaches out a foot for it
		var rad := PlayerState.CAPSULE_RADIUS + rb + pl.reach_bonus
		if _is_chasing(pl.intent):
			rad += 0.45
		# solve in the player's frame (players move during the sub-step too)
		var rel_v := Vector3(seg.x - pl.vel.x * SimConfig.SUB_DT, 0.0,
			seg.z - pl.vel.z * SimConfig.SUB_DT)
		var d0 := Vector3(p0.x - pl.pos.x, 0.0, p0.z - pl.pos.z)
		var a := rel_v.x * rel_v.x + rel_v.z * rel_v.z
		var bq := 2.0 * (d0.x * rel_v.x + d0.z * rel_v.z)
		var c := d0.x * d0.x + d0.z * d0.z - rad * rad
		var toi := -1.0
		if c <= 0.0:
			toi = 0.0
		elif a > 1e-9:
			var disc := bq * bq - 4.0 * a * c
			if disc < 0.0:
				continue
			var sq := sqrt(disc)
			var t1 := (-bq - sq) / (2.0 * a)
			if t1 >= 0.0 and t1 <= 1.0:
				toi = t1
			else:
				var t2 := (-bq + sq) / (2.0 * a)
				if t2 >= 0.0 and t2 <= 1.0 and c > 0.0 and t1 < 0.0:
					toi = 0.0
		if toi < 0.0:
			continue
		# vertical extent: body up to shoulder, plus jump reach for a header. A
		# goalkeeper's hands go higher than a head does (3.9).
		var y := lerpf(p0.y, p1.y, toi)
		var top := pl.head_top()
		if pl.is_gk and Pitch.in_penalty_area(pl.team, pl.pos):
			top += GkHandsResolver.vertical_reach(pl)
		if y > top + rb or y < 0.0:
			continue
		if toi < best_toi - 1e-9 or (absf(toi - best_toi) <= 1e-9 and i < best_pid):
			best_toi = toi
			best_pid = i
	if best_pid < 0:
		return {}
	return {"toi": best_toi, "pid": best_pid}

static func _is_chasing(intent: int) -> bool:
	match intent:
		PlayerState.Intent.PURSUE, PlayerState.Intent.RECEIVE, PlayerState.Intent.KICK, \
		PlayerState.Intent.DRIBBLE, PlayerState.Intent.TACKLE, PlayerState.Intent.GK_SAVE, \
		PlayerState.Intent.RESTART_TAKE:
			return true
		_:
			return false

## L2 5.1: boundary and goal detection at sub-step resolution, against the swept
## segment rather than a per-tick sample. The crossing point is written here so
## that INVARIANT 1 stays true — Boundary itself only reports.
static func _check_boundary(ctx: SimContext, p0: Vector3, p1: Vector3) -> bool:
	var res := Boundary.test_segment(ctx, p0, p1)
	if res.is_empty():
		return false
	var b := ctx.world.ball
	b.pos = res["pos"]
	b.vel = Vector3.ZERO
	b.spin = Vector3.ZERO
	if bool(res["goal"]):
		ctx.goal_scored = true
		ctx.request_dead_ball(RestartState.Kind.KICKOFF, int(res["conceding_team"]),
			res["pos"], "goal")
		ctx.dead_ball["scoring_team"] = int(res["scoring_team"])
	else:
		ctx.request_dead_ball(int(res["kind"]), int(res["team"]), res["pos"], String(res["reason"]))
	return true

# --- sanctioned mutations ----------------------------------------------------

static func apply_impulse(b: BallState, impulse: Vector3, spin_delta: Vector3, cfg: SimConfig) -> void:
	b.vel += impulse / cfg.f("ball.mass")
	b.spin += spin_delta
	var max_v: float = cfg.f("kick.max_speed") * 1.4
	if b.vel.length() > max_v:
		b.vel = b.vel.normalized() * max_v

static func set_velocity(b: BallState, v: Vector3, spin: Vector3) -> void:
	b.vel = v
	b.spin = spin

## Snapshot restore. Deserialising a world writes the ball's position by
## definition; keeping that write in this file is what lets INVARIANT 1 stay a
## one-line grep.
static func restore(b: BallState, pos: Vector3, vel: Vector3, spin: Vector3) -> void:
	b.pos = pos
	b.vel = vel
	b.spin = spin

## Dead-ball placement. The only position write outside the integrator, kept in
## this file deliberately so INVARIANT 1 stays checkable by grep, and legal only
## while the ball is out of play.
static func place_for_restart(s: WorldState, pos: Vector3, cfg: SimConfig) -> void:
	assert(s.play_state != WorldState.Play.LIVE)
	s.ball.pos = Vector3(pos.x, cfg.f("ball.radius"), pos.z)
	s.ball.vel = Vector3.ZERO
	s.ball.spin = Vector3.ZERO
	s.ball.rolling = false

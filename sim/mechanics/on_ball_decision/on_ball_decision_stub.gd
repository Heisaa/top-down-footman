class_name OnBallDecisionStub
extends OnBallDecisionResolver

## L2 2.6: greedy scoring over a small option set. Shoot inside a distance
## threshold; otherwise pass to the furthest-forward teammate passing a crude lane
## check; otherwise carry, or clear it.
##
## This is the most obviously wrong part of the vertical slice when watched. It is
## replaced wholesale by items 6 and 7; its only job here is to keep the ball
## moving so the terminal mechanics get exercised.

func update(ctx: SimContext, pid: int) -> void:
	var s := ctx.world
	var cfg := ctx.cfg
	var p: PlayerState = s.players[pid]
	var b := s.ball
	var attacking_goal := 1 - p.team
	var goal_dist := Pitch.dist_to_goal(b.pos, attacking_goal)
	var press := Pressure.on(pid)

	# --- shoot ---
	var shoot_range: float = cfg.f("decision.shoot_range")
	if goal_dist < shoot_range and Pitch.goal_angle(b.pos, attacking_goal) > cfg.f("decision.shoot_min_angle"):
		# aim for a corner, not the middle: a shot aimed at the centre of the goal
		# is a shot aimed at the goalkeeper
		var r := ctx.rng.stream(RngBank.Stream.DECISION)
		var side := 1.0 if r.randf() < 0.5 else -1.0
		var lateral := side * (Pitch.GOAL_HALF - 0.55) * clampf(absf(r.randfn(0.75, 0.28)), 0.0, 1.0)
		var height := clampf(absf(r.randfn(0.5, 0.5)), 0.15, Pitch.GOAL_HEIGHT - 0.5)
		var gx := Pitch.goal_line_x(attacking_goal)
		p.intent = PlayerState.Intent.KICK
		p.kick_intent = KickIntent.make(KickIntent.Kind.SHOT,
			Vector3(gx, height, Pitch.HALF_WIDTH + lateral),
			false, clampf(press, 0.0, 1.0), -1, 1.0)
		p.commit_target = -1
		_head_for_ball(ctx, p)
		return

	# --- pass ---
	var best := -1
	var best_score := -1e9
	var best_target := Vector3.ZERO
	var dir := Pitch.attack_dir(p.team)
	for i in s.active_ids:
		if i == pid:
			continue
		var m: PlayerState = s.players[i]
		if m.team != p.team or m.is_gk:
			continue
		var lead := m.pos + m.vel * 0.45
		var d := Vector3(lead.x - b.pos.x, 0.0, lead.z - b.pos.z).length()
		if d < 4.0 or d > cfg.f("decision.pass_max"):
			continue
		if not _lane_clear(ctx, p, lead, cfg):
			continue
		# how free is the receiver, and how much ground does the pass gain?
		var open := _nearest_opponent_dist(ctx, p.team, lead)
		var progress := (lead.x - b.pos.x) * dir
		var score := progress * 1.2 + minf(open, 10.0) * 0.8 - d * 0.10
		if score > best_score:
			best_score = score
			best = i
			best_target = lead
	if best >= 0:
		var dist := Vector3(best_target.x - b.pos.x, 0.0, best_target.z - b.pos.z).length()
		p.intent = PlayerState.Intent.KICK
		p.kick_intent = KickIntent.make(KickIntent.Kind.PASS, best_target, dist > 28.0,
			clampf(press, 0.0, 1.0), best, 1.0)
		p.commit_target = best
		_head_for_ball(ctx, p)
		return

	# --- no option and under pressure: clear it ---
	if press > cfg.f("decision.clear_pressure"):
		var upfield := Vector3(clampf(p.pos.x + dir * 45.0, 3.0, Pitch.LENGTH - 3.0), 0.0,
			clampf(p.pos.z + (14.0 if p.pos.z < Pitch.HALF_WIDTH else -14.0), 2.0, Pitch.WIDTH - 2.0))
		p.intent = PlayerState.Intent.KICK
		p.kick_intent = KickIntent.make(KickIntent.Kind.CLEAR, upfield, true, 1.0, -1, 1.0)
		_head_for_ball(ctx, p)
		return

	# --- carry ---
	p.intent = PlayerState.Intent.DRIBBLE
	p.kick_intent = null
	p.move_target = _carry_target(ctx, p, dir)
	p.move_speed_frac = 1.0

## Run at the goal, but away from the nearest opponent rather than into them.
func _carry_target(ctx: SimContext, p: PlayerState, dir: float) -> Vector3:
	var s := ctx.world
	var goal := Pitch.goal_mouth_centre(1 - p.team)
	var to_goal := Vector3(goal.x - p.pos.x, 0.0, goal.z - p.pos.z).normalized()
	var nearest := -1
	var nd := 1e9
	for i in s.active_ids:
		var o: PlayerState = s.players[i]
		if o.team == p.team:
			continue
		var d := Vector3(o.pos.x - p.pos.x, 0.0, o.pos.z - p.pos.z).length()
		if d < nd:
			nd = d
			nearest = i
	var run := to_goal
	if nearest >= 0 and nd < 6.0:
		var away := Vector3(p.pos.x - s.players[nearest].pos.x, 0.0, p.pos.z - s.players[nearest].pos.z)
		if away.length() > 0.05:
			run = (to_goal * 0.6 + away.normalized() * 0.8).normalized()
	return Pitch.clamp_to_pitch(p.pos + run * 12.0, 2.0)

func _head_for_ball(ctx: SimContext, p: PlayerState) -> void:
	p.move_target = Decisions.chase_point(ctx, p, 1.2)
	p.move_speed_frac = 1.0
	# "adjusting your feet": line the stride up with the ball (3.4)
	var t := Reach.time_to_point(p, p.move_target, ctx.cfg)
	StrikeWindow.adjust_towards_plant(p, t, ctx.cfg)

static func _nearest_opponent_dist(ctx: SimContext, team: int, at: Vector3) -> float:
	var s := ctx.world
	var best := 1e9
	for i in s.active_ids:
		var o: PlayerState = s.players[i]
		if o.team == team:
			continue
		best = minf(best, Vector3(o.pos.x - at.x, 0.0, o.pos.z - at.z).length())
	return best

## Crude lane check: no opponent inside a narrow cone between ball and target.
func _lane_clear(ctx: SimContext, p: PlayerState, target: Vector3, cfg: SimConfig) -> bool:
	var s := ctx.world
	var from := s.ball.pos
	var seg := Vector3(target.x - from.x, 0.0, target.z - from.z)
	var length := seg.length()
	if length < 0.1:
		return false
	var dir := seg / length
	var tol := tan(deg_to_rad(cfg.f("decision.lane_clear_deg")))
	# anything further from the ball than the corridor's own diagonal cannot be in
	# it: one squared compare instead of a projection per opponent
	var cutoff := length + 3.0
	var cutoff2 := cutoff * cutoff
	for i in s.active_ids:
		var o: PlayerState = s.players[i]
		if o.team == p.team:
			continue
		var qx := o.pos.x - from.x
		var qz := o.pos.z - from.z
		if qx * qx + qz * qz > cutoff2:
			continue
		var rel := Vector3(qx, 0.0, qz)
		var along := rel.dot(dir)
		if along <= 0.8 or along >= length:
			continue
		var perp := (rel - dir * along).length()
		if perp < minf(maxf(0.9, tol * along), 3.0):
			return false
	return true

class_name RestartGeometry
extends RefCounted

## Where the ball goes and who takes it, per dead-ball type. Shared by the crude
## handler (2.7) and the real choreography (5.6) so the two cannot disagree about
## the laws — they differ only in timing and shape.

static func placement(kind: int, team: int, at: Vector3) -> Vector3:
	match kind:
		RestartState.Kind.KICKOFF:
			return Pitch.CENTRE
		RestartState.Kind.THROW_IN:
			return Vector3(clampf(at.x, 1.0, Pitch.LENGTH - 1.0), 0.0,
				0.0 if at.z < Pitch.HALF_WIDTH else Pitch.WIDTH)
		RestartState.Kind.GOAL_KICK:
			var gx := Pitch.goal_line_x(team)
			var dir := Pitch.attack_dir(team)
			return Vector3(gx + dir * Pitch.SIX_YARD_DEPTH, 0.0,
				Pitch.HALF_WIDTH + (Pitch.SIX_YARD_HALF_WIDTH * 0.5 * (1.0 if at.z > Pitch.HALF_WIDTH else -1.0)))
		RestartState.Kind.CORNER:
			var cx := Pitch.goal_line_x(1 - team)
			return Vector3(cx, 0.0, 0.0 if at.z < Pitch.HALF_WIDTH else Pitch.WIDTH)
		RestartState.Kind.PENALTY:
			return Pitch.penalty_spot(1 - team)
		_:
			return Pitch.clamp_to_pitch(Vector3(at.x, 0.0, at.z), 0.5)

static func setup_ticks(cfg: SimConfig, kind: int) -> int:
	var base := 90
	match kind:
		RestartState.Kind.KICKOFF:
			base = cfg.i("restart.kickoff_ticks")
		RestartState.Kind.THROW_IN:
			base = cfg.i("restart.throw_in_ticks")
		RestartState.Kind.GOAL_KICK:
			base = cfg.i("restart.goal_kick_ticks")
		RestartState.Kind.CORNER:
			base = cfg.i("restart.corner_ticks")
		RestartState.Kind.FREE_KICK:
			base = cfg.i("restart.free_kick_ticks")
		RestartState.Kind.PENALTY:
			base = cfg.i("restart.penalty_ticks")
		RestartState.Kind.DROPPED_BALL:
			base = cfg.i("restart.dropped_ball_ticks")
	# 9.3 owns the compression: timings are written realistic and scaled here,
	# never written pre-compressed.
	return maxi(6, int(round(float(base) / maxf(cfg.f("restart.urgency"), 0.05))))

static func opponent_distance(kind: int) -> float:
	match kind:
		RestartState.Kind.THROW_IN:
			return 2.0
		RestartState.Kind.KICKOFF:
			return Pitch.CENTRE_CIRCLE_R
		RestartState.Kind.PENALTY:
			return Pitch.CENTRE_CIRCLE_R
		_:
			return 9.15

## Nearest eligible taker; the goalkeeper takes goal kicks and their own holds.
static func choose_taker(ctx: SimContext, kind: int, team: int, pos: Vector3, role_aware: bool) -> int:
	var s := ctx.world
	if kind == RestartState.Kind.GOAL_KICK or (kind == RestartState.Kind.FREE_KICK and Pitch.in_penalty_area(team, pos)):
		var gk := s.goalkeeper_of(team)
		if gk >= 0:
			return gk
	var best := -1
	var best_score := 1e9
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		if p.team != team:
			continue
		if p.is_gk and kind != RestartState.Kind.GOAL_KICK:
			continue
		var d := Vector3(p.pos.x - pos.x, 0.0, p.pos.z - pos.z).length()
		var score := d
		if role_aware:
			match kind:
				RestartState.Kind.CORNER, RestartState.Kind.FREE_KICK:
					# a better striker of the ball is worth a short walk
					score = d * 0.6 + (1.0 - p.attr01(Attributes.A.CROSSING)) * 12.0
				RestartState.Kind.PENALTY:
					score = (1.0 - p.attr01(Attributes.A.FINISHING)) * 40.0 + d * 0.05
				RestartState.Kind.THROW_IN:
					score = d
		if score < best_score:
			best_score = score
			best = i
	if best < 0:
		for i in s.active_ids:
			if s.players[i].team == team:
				return i
	return best

## The kick the taker will play once the restart resumes.
static func kick_intent_for(ctx: SimContext, taker: int, kind: int) -> KickIntent:
	var s := ctx.world
	var p: PlayerState = s.players[taker]
	var dir := Pitch.attack_dir(p.team)
	var ball := s.ball.pos
	match kind:
		RestartState.Kind.PENALTY:
			var goal := Pitch.goal_centre(1 - p.team)
			return KickIntent.make(KickIntent.Kind.SHOT, Vector3(goal.x, 0.9, goal.z), false, 0.2, -1, 1.0)
		RestartState.Kind.CORNER:
			var target := Pitch.goal_mouth_centre(1 - p.team) + Vector3(dir * 7.0, 0.0, 0.0)
			return KickIntent.make(KickIntent.Kind.CROSS, target, true, 0.3, -1, 1.0)
		RestartState.Kind.GOAL_KICK:
			var far := Vector3(clampf(ball.x + dir * 45.0, 5.0, Pitch.LENGTH - 5.0), 0.0,
				Pitch.HALF_WIDTH + (12.0 if ball.z < Pitch.HALF_WIDTH else -12.0))
			return KickIntent.make(KickIntent.Kind.GK_DISTRIBUTION, far, true, 0.2, -1, 1.0)
		_:
			if p.is_gk:
				var far2 := Vector3(clampf(ball.x + dir * 42.0, 5.0, Pitch.LENGTH - 5.0), 0.0,
					Pitch.HALF_WIDTH + (14.0 if ball.z < Pitch.HALF_WIDTH else -14.0))
				return KickIntent.make(KickIntent.Kind.GK_DISTRIBUTION, far2, true, 0.2, -1, 1.0)
			var mate := _best_short_option(ctx, taker)
			if mate >= 0:
				var m: PlayerState = s.players[mate]
				return KickIntent.make(KickIntent.Kind.PASS, m.pos + m.vel * 0.3,
					false, 0.2, mate, 1.0)
			var up := Vector3(clampf(ball.x + dir * 25.0, 3.0, Pitch.LENGTH - 3.0), 0.0,
				clampf(ball.z, 3.0, Pitch.WIDTH - 3.0))
			return KickIntent.make(KickIntent.Kind.PASS, up, true, 0.3, -1, 1.0)

static func _best_short_option(ctx: SimContext, taker: int) -> int:
	var s := ctx.world
	var p: PlayerState = s.players[taker]
	var best := -1
	var best_score := -1e9
	var dir := Pitch.attack_dir(p.team)
	for i in s.active_ids:
		var m: PlayerState = s.players[i]
		if i == taker or m.team != p.team:
			continue
		var d := Vector3(m.pos.x - s.ball.pos.x, 0.0, m.pos.z - s.ball.pos.z).length()
		if d < 5.0 or d > 30.0:
			continue
		var open := 1e9
		for j in s.active_ids:
			var o: PlayerState = s.players[j]
			if o.team == p.team:
				continue
			open = minf(open, Vector3(o.pos.x - m.pos.x, 0.0, o.pos.z - m.pos.z).length())
		var score := (m.pos.x - s.ball.pos.x) * dir * 0.5 + minf(open, 12.0) - d * 0.2
		if score > best_score:
			best_score = score
			best = i
	return best

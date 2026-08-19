class_name ContactDispatch
extends RefCounted

## Turns "the ball touched player N" into exactly one mechanic call. Body contact
## is always live and never filtered by intent: a ball striking an unaware player
## deflects (L2 3.2), and those deflections are counted, not invisible.

static func resolve(ctx: SimContext, pid: int) -> void:
	var s := ctx.world
	var cfg := ctx.cfg
	var p: PlayerState = s.players[pid]
	var b := s.ball

	# stubbed interception may decline the contact; the real one never does (4.2)
	if not ctx.mset.interception.allows_contact(ctx, pid):
		return

	# --- aerial contact ---
	if b.pos.y >= cfg.f("header.reach_low") - 0.15:
		if _try_goalkeeper(ctx, pid):
			return
		var candidates := _aerial_candidates(ctx, pid)
		var winner := pid
		var weak := PackedInt32Array()
		if candidates.size() > 1:
			var out := ctx.mset.aerial_duel.contest(ctx, candidates)
			winner = int(out["winner"])
			weak = out["weak"]
			ctx.emit(EventTypes.DUEL_AERIAL, winner, s.players[winner].team, b.pos,
				{"contenders": candidates.size()})
		var w: PlayerState = s.players[winner]
		var attacking := _is_attacking_third(w)
		var imp := ctx.mset.header.resolve(ctx, winner, attacking)
		if imp.made_contact:
			BallPhysics.set_velocity(b, imp.launch_vel, imp.spin)
			# Every other contact path sets a lockout (kick 14, dribble 10, first
			# touch 12, deflection 9, GK parry 8); this one did not, and it is the
			# only path where the ball can come straight back down onto the same
			# head. A header sends the ball up, so the 0.02 m separation nudge in
			# the integrator buys almost no horizontal clearance, and the player
			# could re-contact on the very next sub-step. Measured: 98% of the
			# item-5 reference's aerial duels were one ball stuck in this loop,
			# the worst single instance 229 contacts.
			w.touch_lockout = 11
			_register_touch(ctx, winner, true, "header")
			if weak.size() > 0:
				# a flick-on off a losing contender: a real source of second balls
				BallPhysics.set_velocity(b, b.vel * 0.75, b.spin)
				s.players[weak[0]].touch_lockout = 9
				_register_touch(ctx, weak[0], false, "flick")
		return

	# --- goalkeeper hands ---
	if _try_goalkeeper(ctx, pid):
		return

	# --- contested ball at feet ---
	var actor := pid
	var contest := _ground_contenders(ctx, pid)
	if contest.size() > 1:
		actor = ctx.mset.ground_duel.resolve(ctx, contest[0], contest[1])
		ctx.emit(EventTypes.DUEL_GROUND, actor, s.players[actor].team, b.pos, {})
	var a: PlayerState = s.players[actor]

	# INVARIANT / 3.4: a player can only play the ball cleanly near a foot plant.
	# Off-phase they still make contact — it is just an uncontrolled one. This is
	# the gate that stops 22 players around a free ball turning into pinball.
	var clean := StrikeWindow.quality_for_ball(a, s.ball, cfg) > cfg.scuff_quality + 0.05

	match a.intent:
		PlayerState.Intent.KICK, PlayerState.Intent.RESTART_TAKE:
			_do_kick(ctx, actor)
		PlayerState.Intent.DRIBBLE:
			if clean:
				_do_dribble(ctx, actor)
			else:
				_do_deflection(ctx, actor)
		PlayerState.Intent.RECEIVE, PlayerState.Intent.PURSUE, PlayerState.Intent.GK_SAVE:
			if clean:
				_do_first_touch(ctx, actor)
			else:
				_do_deflection(ctx, actor)
		PlayerState.Intent.MARK:
			# a marker whose foot meets the ball has intercepted it (4.2): contact is
			# geometry, control is the first touch's problem
			if clean:
				_do_first_touch(ctx, actor)
				ctx.emit(EventTypes.INTERCEPTION, actor, a.team, s.ball.pos, {"how": "marking"})
			else:
				_do_deflection(ctx, actor)
		_:
			# a tackling player is not controlling the ball; their challenge is a
			# separate mechanic (4.4) and this contact is just contact
			_do_deflection(ctx, actor)

# --- individual resolutions --------------------------------------------------

static func _do_kick(ctx: SimContext, pid: int) -> void:
	var s := ctx.world
	var p: PlayerState = s.players[pid]
	var b := s.ball
	if p.kick_intent == null:
		_do_first_touch(ctx, pid)
		return
	var intent := p.kick_intent
	var imp := ctx.mset.kick.resolve(ctx, pid, intent)
	if not imp.made_contact:
		_do_first_touch(ctx, pid)
		return
	BallPhysics.set_velocity(b, imp.launch_vel, imp.spin)
	p.touch_lockout = 14
	p.kick_intent = null
	p.intent = PlayerState.Intent.SUPPORT
	_register_touch(ctx, pid, true, "kick")

	# Pressure at the strike instant, on both ends of the ball. The belief tables
	# (6.2) are fitted against a pressure coordinate the agent can supply at
	# decision time, and it is not recoverable from the log without this.
	var data := {"quality": snappedf(imp.quality, 0.01), "scuffed": imp.scuffed,
		"press": snappedf(Pressure.on(pid), 0.01)}
	if intent.is_shot():
		data["dist"] = snappedf(Pitch.dist_to_goal(b.pos, 1 - p.team), 0.1)
		data["xg"] = snappedf(XgSurface.value(b.pos, p.team), 0.001)
		ctx.emit(EventTypes.SHOT, pid, p.team, b.pos, data)
		ctx.pending_shot = {"player": pid, "team": p.team, "tick": s.tick, "xg": data["xg"]}
		ctx.pending_pass = {}
	else:
		data["receiver"] = intent.receiver
		data["kind"] = intent.kind
		if intent.receiver >= 0:
			data["press_recv"] = snappedf(Pressure.on(intent.receiver), 0.01)
		data["to"] = [snappedf(intent.target.x, 0.1), snappedf(intent.target.z, 0.1)]
		ctx.emit(EventTypes.PASS, pid, p.team, b.pos, data)
		ctx.pending_pass = {"player": pid, "team": p.team, "receiver": intent.receiver,
			"tick": s.tick, "kind": intent.kind}
		# offside is captured at the kick instant and adjudicated later (5.2)
		ctx.mset.offside.on_kick(ctx, pid, intent)

static func _do_dribble(ctx: SimContext, pid: int) -> void:
	var p: PlayerState = ctx.world.players[pid]
	var imp := ctx.mset.dribble.push(ctx, pid)
	if not imp.made_contact:
		_do_first_touch(ctx, pid)
		return
	BallPhysics.set_velocity(ctx.world.ball, imp.launch_vel, imp.spin)
	p.touch_lockout = 10
	_register_touch(ctx, pid, true, "dribble")

static func _do_first_touch(ctx: SimContext, pid: int) -> void:
	var p: PlayerState = ctx.world.players[pid]
	var res := ctx.mset.first_touch.resolve(ctx, pid)
	BallPhysics.set_velocity(ctx.world.ball, res.vel, res.spin)
	p.touch_lockout = 12
	if p.intent == PlayerState.Intent.RECEIVE or p.intent == PlayerState.Intent.PURSUE:
		p.intent = PlayerState.Intent.DRIBBLE
	_register_touch(ctx, pid, true, "first_touch")

static func _do_deflection(ctx: SimContext, pid: int) -> void:
	var cfg := ctx.cfg
	var s := ctx.world
	var p: PlayerState = s.players[pid]
	var b := s.ball
	var n := Vector3(b.pos.x - p.pos.x, 0.0, b.pos.z - p.pos.z)
	if n.length() < 0.01:
		n = -b.vel
	n = n.normalized()
	var e := cfg.rest_body
	var v := b.vel - n * (1.0 + e) * b.vel.dot(n)
	v += Vector3(p.vel.x, 0.0, p.vel.z) * 0.35
	var spin := b.spin + n.cross(Vector3.UP) * 6.0
	BallPhysics.set_velocity(b, v, spin)
	p.touch_lockout = 9
	_register_touch(ctx, pid, false, "deflection")

## Goalkeeper handling inside their own area. Returns true if the keeper dealt
## with the ball.
static func _try_goalkeeper(ctx: SimContext, pid: int) -> bool:
	var s := ctx.world
	var p: PlayerState = s.players[pid]
	if not GkHandsResolver.can_handle(ctx, pid):
		return false
	var b := s.ball
	var res := ctx.mset.gk_hands.resolve(ctx, pid)
	match res.action:
		GkResult.Action.HOLD:
			_register_touch(ctx, pid, true, "gk_hold")
			_log_save(ctx, pid, "hold")
			BallPhysics.set_velocity(b, Vector3.ZERO, Vector3.ZERO)
			ctx.request_dead_ball(RestartState.Kind.FREE_KICK, p.team, b.pos, "gk_hold")
			return true
		GkResult.Action.PARRY, GkResult.Action.PUNCH:
			BallPhysics.set_velocity(b, res.vel, res.spin)
			p.touch_lockout = 8
			_register_touch(ctx, pid, true, "gk_parry")
			_log_save(ctx, pid, "parry" if res.action == GkResult.Action.PARRY else "punch")
			return true
		_:
			return false

static func _log_save(ctx: SimContext, gk: int, how: String) -> void:
	if ctx.pending_shot.is_empty():
		return
	var sh: Dictionary = ctx.pending_shot
	if int(sh["team"]) == ctx.world.players[gk].team:
		return
	ctx.emit(EventTypes.SAVE, gk, ctx.world.players[gk].team, ctx.world.ball.pos,
		{"shooter": sh["player"], "how": how})
	ctx.pending_shot = {}

# --- shared bookkeeping ------------------------------------------------------

static func _register_touch(ctx: SimContext, pid: int, deliberate: bool, how: String) -> void:
	var s := ctx.world
	var p: PlayerState = s.players[pid]
	var b := s.ball
	b.last_toucher = pid
	b.last_touch_tick = s.tick
	if deliberate:
		b.last_deliberate_toucher = pid
		b.last_deliberate_tick = s.tick
	p.last_touch_tick = s.tick
	ctx.referee.note_touch(ctx, pid, deliberate)
	ctx.emit(EventTypes.TOUCH, pid, p.team, b.pos, {"deliberate": deliberate, "how": how})
	_resolve_pending_pass(ctx, pid, deliberate)
	if deliberate:
		ctx.mset.offside.adjudicate(ctx, pid)

static func _resolve_pending_pass(ctx: SimContext, pid: int, deliberate: bool) -> void:
	if ctx.pending_pass.is_empty():
		return
	var pp: Dictionary = ctx.pending_pass
	if int(pp["player"]) == pid:
		return
	var s := ctx.world
	var p: PlayerState = s.players[pid]
	if p.team == int(pp["team"]):
		ctx.emit(EventTypes.PASS_COMPLETE, int(pp["player"]), p.team, s.ball.pos,
			{"receiver": pid, "intended": pp["receiver"]})
	else:
		ctx.emit(EventTypes.PASS_LOST, int(pp["player"]), int(pp["team"]), s.ball.pos,
			{"taken_by": pid})
		if deliberate:
			ctx.emit(EventTypes.INTERCEPTION, pid, p.team, s.ball.pos, {})
	ctx.pending_pass = {}

# --- contest gathering -------------------------------------------------------

static func _aerial_candidates(ctx: SimContext, pid: int) -> PackedInt32Array:
	var s := ctx.world
	var out := PackedInt32Array()
	out.append(pid)
	for i in s.active_ids:
		if i == pid:
			continue
		var o: PlayerState = s.players[i]
		if o.touch_lockout > 0:
			continue
		# An aerial duel is a contest between OPPONENTS. Two team-mates arriving
		# under the same ball is a communication problem, not a duel, and counting
		# it as one both inflates the metric and hands the ball to a "winner" who
		# was never contesting anybody.
		if o.team == s.players[pid].team:
			continue
		# Anyone challenging for the same dropping ball is a contender, whether or not
		# their own head is in the volume at this exact instant — otherwise the
		# capsule test decides aerial duels and the duel mechanic never runs.
		var d := Vector3(o.pos.x - s.ball.pos.x, 0.0, o.pos.z - s.ball.pos.z).length()
		if d < 2.2:
			out.append(i)
	return out

static func _ground_contenders(ctx: SimContext, pid: int) -> PackedInt32Array:
	var s := ctx.world
	var out := PackedInt32Array()
	out.append(pid)
	for i in s.active_ids:
		if i == pid:
			continue
		var o: PlayerState = s.players[i]
		if o.team == s.players[pid].team or o.touch_lockout > 0:
			continue
		var d := Vector3(o.pos.x - s.ball.pos.x, 0.0, o.pos.z - s.ball.pos.z).length()
		if d < 1.0:
			out.append(i)
			break
	return out

static func _is_attacking_third(p: PlayerState) -> bool:
	if p.team == 0:
		return p.pos.x > Pitch.LENGTH - 30.0
	return p.pos.x < 30.0

class_name Contests
extends RefCounted

## Player-on-player contests that are not ball contacts: tackles and jumps. Ball
## contacts are dispatched by the integrator (ContactDispatch); these are decided
## per base tick, before the ball moves.

static func update(ctx: SimContext) -> void:
	var s := ctx.world
	if s.play_state != WorldState.Play.LIVE:
		return
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		if p.intent == PlayerState.Intent.TACKLE and p.touch_lockout <= 0:
			_try_tackle(ctx, i)
		elif _should_jump(ctx, p):
			Locomotion.begin_jump(p, ctx.cfg)
	_body_challenges(ctx)

## L2 4.9: "tackles AND COLLISIONS emit a record". A challenge that never gets a
## foot to the ball is exactly the contact a referee has to judge, so body contact
## between opponents near the ball produces a record like any tackle does — and,
## as with tackles, nothing here decides whether it was a foul.
static func _body_challenges(ctx: SimContext) -> void:
	var s := ctx.world
	var reach := PlayerState.CAPSULE_RADIUS * 2.0 + 0.12
	var reach2 := reach * reach
	var ids := s.active_ids
	for a in range(ids.size()):
		var i := ids[a]
		var pi: PlayerState = s.players[i]
		if pi.challenge_cooldown > 0:
			continue
		for b in range(a + 1, ids.size()):
			var j := ids[b]
			var pj: PlayerState = s.players[j]
			if pj.team == pi.team or pj.challenge_cooldown > 0:
				continue
			var dx := pj.pos.x - pi.pos.x
			var dz := pj.pos.z - pi.pos.z
			var d2 := dx * dx + dz * dz
			if d2 > reach2:
				continue
			var d := sqrt(d2)
			# only contests near the ball are challenges; elsewhere it is jostling
			var ball_d := minf(
				Vector3(s.ball.pos.x - pi.pos.x, 0.0, s.ball.pos.z - pi.pos.z).length(),
				Vector3(s.ball.pos.x - pj.pos.x, 0.0, s.ball.pos.z - pj.pos.z).length())
			if ball_d > 4.0:
				continue
			var inv := 1.0 / maxf(d, 0.01)
			var ux := dx * inv
			var uz := dz * inv
			var closing_i := pi.vel.x * ux + pi.vel.z * uz
			var closing_j := -(pj.vel.x * ux + pj.vel.z * uz)
			var closing := closing_i + closing_j
			if closing < 1.2:
				continue
			var aggressor := i if closing_i >= closing_j else j
			var victim := j if aggressor == i else i
			var va: PlayerState = s.players[aggressor]
			var vv: PlayerState = s.players[victim]
			var to_agg := Vector3(va.pos.x - vv.pos.x, 0.0, va.pos.z - vv.pos.z)
			var angle := absf(wrapf(atan2(to_agg.z, to_agg.x) - vv.facing, -PI, PI))
			var ball_first := s.tick - va.last_touch_tick < 8
			var point := Vector3((pi.pos.x + pj.pos.x) * 0.5, 0.0, (pi.pos.z + pj.pos.z) * 0.5)
			ctx.contacts.append(ContactRecord.make(aggressor, victim, ball_first, closing, angle, point, s.tick))
			ctx.emit(EventTypes.CHALLENGE, aggressor, s.players[aggressor].team, point,
				{"victim": victim, "closing": snappedf(closing, 0.1), "ball_first": ball_first})
			pi.challenge_cooldown = 45
			pj.challenge_cooldown = 45
			break

static func _try_tackle(ctx: SimContext, tackler: int) -> void:
	var s := ctx.world
	var p: PlayerState = s.players[tackler]
	var carrier := p.commit_target
	if carrier < 0 or carrier >= WorldState.PLAYER_COUNT:
		return
	var c: PlayerState = s.players[carrier]
	if not c.active or c.team == p.team:
		return
	if not TackleResolver.in_range(ctx, tackler, carrier):
		return
	# a tackle is a strike like any other: it needs a planted foot (3.4). Lunging
	# off-phase is how a defender ends up on the floor, not how they win the ball.
	if StrikeWindow.quality(p, ctx.cfg) <= ctx.cfg.f("strike.scuff_quality") + 0.05:
		return
	# A defender challenges when they believe they can reach it, not only when they
	# will: the attempts that fall short are exactly the ones the referee has to
	# judge (4.4 / 5.3).
	var ball_d := Vector3(s.ball.pos.x - p.pos.x, 0.0, s.ball.pos.z - p.pos.z).length()
	if ball_d > ctx.cfg.f("contest.tackle_range") + 0.7:
		return
	# and only when actually facing the ball: a defender jockeying alongside is
	# not making a challenge every tick they happen to be in range
	var to_ball := Vector3(s.ball.pos.x - p.pos.x, 0.0, s.ball.pos.z - p.pos.z)
	if to_ball.length() > 0.05 and p.facing_vec().dot(to_ball.normalized()) < 0.35:
		return
	var res := ctx.mset.tackle.attempt(ctx, tackler, carrier)
	p.touch_lockout = 90
	if res.record != null:
		ctx.contacts.append(res.record)
	ctx.emit(EventTypes.TACKLE, tackler, p.team, s.ball.pos,
		{"target": carrier, "won": res.dislodged})
	if res.made_contact_with_ball:
		BallPhysics.set_velocity(s.ball, res.ball_vel, res.ball_spin)
		s.ball.last_toucher = tackler
		s.ball.last_touch_tick = s.tick
		if res.dislodged:
			s.ball.last_deliberate_toucher = tackler
			s.ball.last_deliberate_tick = s.tick
		ctx.referee.note_touch(ctx, tackler, res.dislodged)
		ctx.emit(EventTypes.TOUCH, tackler, p.team, s.ball.pos,
			{"deliberate": res.dislodged, "how": "tackle"})

## Jump timing is gated like a strike window (3.8): a player jumps when the ball
## will arrive in their head volume soon, and a mistimed jump makes a weak contact
## rather than a miss.
static func _should_jump(ctx: SimContext, p: PlayerState) -> bool:
	if p.jump_t > 0.0:
		return false
	var b := ctx.world.ball
	if b.pos.y < 1.4 and b.vel.y <= 0.0:
		return false
	var d := Vector3(b.pos.x - p.pos.x, 0.0, b.pos.z - p.pos.z).length()
	if d > 2.5:
		return false
	var t := Ballistics.time_to_reach_point(b.pos, b.vel, b.spin, p.pos, 1.2, ctx.cfg, 1.2)
	if t < 0.0:
		return false
	# jump so the apex lands near the ball's arrival
	var rise := 2.0 * (2.6 + 1.6 * p.attr01(Attributes.A.JUMPING)) / ctx.cfg.f("ball.gravity") * 0.5
	return absf(t - rise) < 0.08

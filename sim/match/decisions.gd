class_name Decisions
extends RefCounted

## Decision tick (10 Hz), staggered by player_id % 6. The stagger is deterministic
## because the phase assignment is a pure function of player index — no
## round-robin counters, no "whoever is ready" (L2 1.2).
##
## Everything below routes into the item 6 mechanics, which are stubbed today.
## This file is the router, not the intelligence.

static func update(ctx: SimContext) -> void:
	var s := ctx.world
	var cfg := ctx.cfg
	var poss := Possession.team_in_possession(s, cfg)
	var loose := Possession.is_loose(s, cfg)
	for i in s.active_ids:
		if s.tick % SimConfig.DECISION_PERIOD != i % SimConfig.DECISION_PERIOD:
			continue
		var p: PlayerState = s.players[i]
		# a restart taker keeps their intent until they have played the ball,
		# otherwise the decision layer walks over the restart every 6 ticks
		if p.intent == PlayerState.Intent.RESTART_TAKE and p.kick_intent != null:
			continue
		if p.is_gk:
			ctx.mset.gk_positioning.update(ctx, i)
			continue
		# a pass is on its way to me: go and receive it
		if not ctx.pending_pass.is_empty() and int(ctx.pending_pass.get("receiver", -1)) == i:
			_receive(ctx, p)
			continue
		# Commitment window: a chase that is re-decided every 0.1 s means two players
		# alternate as "nearest" and neither ever arrives. Once committed, stay
		# committed for a beat. (Item 6.5 owns the real version of this.)
		var committed := s.tick < p.pursue_until
		if not committed:
			committed = ctx.mset.loose_ball.commit(ctx, i)
			if committed:
				p.pursue_until = s.tick + 45
		if not committed:
			p.pursue_until = -1
			ctx.mset.off_ball.update(ctx, i)
			continue
		var my_time := Reach.time_to_point_cached(i, s.ball.pos)
		# "on the ball" is a distance question, not a Reach question: a player
		# sprinting alongside the ball has a long Reach time to it and is still the
		# one who has to decide what to do with it.
		var ball_dist := Vector3(s.ball.pos.x - p.pos.x, 0.0, s.ball.pos.z - p.pos.z).length()
		# An opponent with the ball at their feet is challenged, not chased: going
		# for the ball as though it were loose is how the tackle mechanic (4.4)
		# ends up never being exercised.
		var carrier := s.ball.last_deliberate_toucher
		# A dribbler's ball is loose between touches by design (3.7), so "an opponent
		# has it" cannot mean "the ball is not loose". It means the last deliberate
		# toucher is an opponent AND they are still favourite to reach it.
		var opponent_on_it := carrier >= 0 and s.players[carrier].team != p.team \
			and Reach.time_to_point_cached(carrier, s.ball.pos) <= my_time + 0.25
		if opponent_on_it:
			_defend(ctx, p)
		elif poss == p.team or loose:
			if my_time < 0.65 or ball_dist < 2.2:
				ctx.mset.on_ball.update(ctx, i)
			else:
				_pursue(ctx, p)
		else:
			_defend(ctx, p)

static func _receive(ctx: SimContext, p: PlayerState) -> void:
	p.intent = PlayerState.Intent.RECEIVE
	p.kick_intent = null
	p.move_target = chase_point(ctx, p, 2.5)
	p.move_speed_frac = 1.0
	StrikeWindow.adjust_towards_plant(p, Reach.time_to_point(p, p.move_target, ctx.cfg), ctx.cfg)

static func _pursue(ctx: SimContext, p: PlayerState) -> void:
	p.intent = PlayerState.Intent.PURSUE
	p.kick_intent = null
	p.move_target = chase_point(ctx, p, 3.0)
	p.move_speed_frac = 1.0

## Where to run: the earliest point on the ball's predicted path this player can
## get to. Chasing the ball's CURRENT position is how a player ends up a metre
## behind a ball that is running away from them, or crossing behind one that is
## running at them.
static func chase_point(ctx: SimContext, p: PlayerState, horizon: float) -> Vector3:
	var b := ctx.world.ball
	var sol := Reach.can_intercept(p, b, horizon, ctx.cfg,
		ctx.mset.interception.reaction_lead(ctx, p.id))
	if sol.ok:
		# If we get there with time to spare the ball is coming TO us: settle on the
		# spot and let it arrive. Running through an interception point at full tilt
		# is how a receiver ends up a metre past a ball that then rolls away behind
		# them.
		p.arrive = sol.margin > 0.25
		return sol.point
	p.arrive = false
	# No interception inside the horizon: run to where the ball comes DOWN. That
	# means the first playable height AFTER the apex — the samples just after a
	# lofted ball leaves the foot are also below head height, and running to those
	# sends the receiver back towards the passer.
	var n := BallPath.count()
	var apex := 0
	var apex_y := -1.0
	for k in range(n):
		var y := BallPath.point_at(k).y
		if y > apex_y:
			apex_y = y
			apex = k
	for k in range(apex, n):
		var pt := BallPath.point_at(k)
		if pt.y <= 1.35:
			return pt
	if n > 0:
		return BallPath.point_at(n - 1)
	var lead := clampf(Vector3(b.pos.x - p.pos.x, 0.0, b.pos.z - p.pos.z).length() / 8.0, 0.0, 0.6)
	return b.pos + Vector3(b.vel.x, 0.0, b.vel.z) * lead

## Opponent has the ball: close them down, and tackle when the ball is playable.
static func _defend(ctx: SimContext, p: PlayerState) -> void:
	var s := ctx.world
	var carrier := s.ball.last_deliberate_toucher
	if carrier < 0 or s.players[carrier].team == p.team:
		_pursue(ctx, p)
		return
	p.commit_target = carrier
	if TackleResolver.in_range(ctx, p.id, carrier):
		p.intent = PlayerState.Intent.TACKLE
		p.kick_intent = null
		p.move_target = s.ball.pos
		p.move_speed_frac = 0.9
		return
	# shielding makes the route to the ball longer, and that is all it does (4.5)
	var penalty := ctx.mset.shield.reach_penalty(ctx, p.id, carrier)
	p.intent = PlayerState.Intent.MARK
	p.kick_intent = null
	var lead: float = clampf(0.25 + penalty, 0.0, 0.8)
	var c: PlayerState = s.players[carrier]
	var goal := Pitch.goal_mouth_centre(p.team)
	var to_goal := Vector3(goal.x - c.pos.x, 0.0, goal.z - c.pos.z).normalized()
	var ahead := Vector3(c.pos.x + c.vel.x * lead, 0.0, c.pos.z + c.vel.z * lead)
	# Jockeying only makes sense once you are goal-side. A defender RECOVERING
	# from behind who holds a goal-side offset is holding station behind the
	# carrier forever — they have to run at them instead.
	var own_goal_dir := -Pitch.attack_dir(p.team)
	var goal_side := (p.pos.x - c.pos.x) * own_goal_dir > 0.0
	p.move_target = Pitch.clamp_to_pitch(ahead + to_goal * 1.1 if goal_side else ahead, 0.5)
	p.move_speed_frac = 1.0

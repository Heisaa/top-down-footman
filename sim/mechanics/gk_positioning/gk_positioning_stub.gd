class_name GkPositioningStub
extends GkPositioningResolver

## Stub keeper movement: sit on the ball-goal line, come off the line as the ball
## nears, and sweep for a loose ball inside the area. Item 6 replaces it.

func update(ctx: SimContext, gk: int) -> void:
	var s := ctx.world
	var cfg := ctx.cfg
	var p: PlayerState = s.players[gk]
	var goal := Pitch.goal_mouth_centre(p.team)
	var to_ball := Vector3(s.ball.pos.x - goal.x, 0.0, s.ball.pos.z - goal.z)
	var dist := to_ball.length()
	var command := p.attr01(Attributes.A.COMMAND_OF_AREA)
	var positioning := p.attr01(Attributes.A.GK_POSITIONING)
	var anticipation := p.attr01(Attributes.A.ANTICIPATION)

	# sweep: come and claim a loose ball inside the area
	var loose := Possession.is_loose(s, cfg)
	if loose and Pitch.in_penalty_area(p.team, s.ball.pos) \
			and Reach.time_to_point_cached(gk, s.ball.pos) < 0.9 + 0.6 * anticipation:
		p.intent = PlayerState.Intent.GK_SAVE
		p.move_target = s.ball.pos
		p.move_speed_frac = 1.0
		return

	# come off the line to narrow the angle — a keeper who stays on their line for
	# a shot from six metres is defending the whole goal from the back of it
	# item 9's conversion inflation also decides how much of the angle the keeper is
	# allowed to take away: a keeper who narrows the angle saves shots, and this is
	# the one place that trade is made explicitly
	var off_line: float = clampf(1.0 + dist * (0.16 + 0.06 * command), 0.8, 6.5 + 4.0 * command)
	off_line *= cfg.gk_coverage_mult
	var dir := to_ball.normalized() if dist > 0.1 else Vector3(Pitch.attack_dir(p.team), 0.0, 0.0)
	var target := goal + dir * off_line
	# stay roughly on the near post line rather than drifting far across
	target.z = clampf(target.z, Pitch.HALF_WIDTH - 7.0, Pitch.HALF_WIDTH + 7.0)
	target.x = clampf(target.x, 0.4, Pitch.LENGTH - 0.4)
	p.intent = PlayerState.Intent.GK_SAVE
	p.move_target = Vector3(target.x, 0.0, target.z)
	p.move_speed_frac = clampf(0.4 + positioning * 0.6, 0.4, 1.0)
	p.kick_intent = null

class_name TackleReal
extends TackleResolver

## L2 4.4. Inputs: closing speed, approach angle, ball position relative to both
## players, tackling vs close_control and strength. Output: a ball impulse plus a
## ContactRecord. Judgement of legality belongs to item 5 and happens nowhere
## here — which is why foul rates can be tuned without touching this file.

func attempt(ctx: SimContext, tackler: int, carrier: int) -> TackleResult:
	var cfg := ctx.cfg
	var s := ctx.world
	var t: PlayerState = s.players[tackler]
	var c: PlayerState = s.players[carrier]
	var b := s.ball
	var r := ctx.rng.stream(RngBank.Stream.TACKLE)
	var res := TackleResult.new()

	var to_ball := Vector3(b.pos.x - t.pos.x, 0.0, b.pos.z - t.pos.z)
	var ball_dist := to_ball.length()
	var closing := (t.vel - c.vel).length()
	var angle := _approach_angle(t, c)

	# can the tackler actually get a foot to the ball? geometry first, then skill
	var reach := cfg.f("contest.tackle_range") + 0.35 * t.attr01(Attributes.A.TACKLING)
	var quality := StrikeWindow.quality(t, cfg)
	var skill := 0.65 * t.attr01(Attributes.A.TACKLING) + 0.35 * quality
	var protect := 0.5 * c.attr01(Attributes.A.CLOSE_CONTROL) + 0.5 * c.attr01(Attributes.A.STRENGTH)
	var margin := (reach - ball_dist) / maxf(reach, 0.1)
	var chance := clampf(0.5 + 0.9 * margin + 0.55 * (skill - protect) - 0.25 * clampf(closing / 8.0, 0.0, 1.0),
		0.02, 0.97)
	var got_ball := r.randf() < chance

	res.made_contact_with_ball = got_ball
	res.dislodged = got_ball
	if got_ball:
		# the ball is knocked away from the carrier, roughly along the tackle, and
		# frequently to neither player
		var dir := (Vector3(b.pos.x - c.pos.x, 0.0, b.pos.z - c.pos.z)).normalized()
		if dir.length() < 0.5:
			dir = t.facing_vec()
		var push := (dir * 0.55 + t.facing_vec() * 0.45).normalized()
		push = push.rotated(Vector3.UP, deg_to_rad(r.randfn(0.0, 30.0)))
		var mag: float = cfg.f("contest.tackle_impulse") * (0.6 + 0.8 * t.attr01(Attributes.A.STRENGTH))
		mag *= clampf(1.0 + r.randfn(0.0, 0.3), 0.4, 1.9)
		res.ball_vel = push * mag + Vector3(0.0, r.randf_range(0.0, 1.4), 0.0)
		res.ball_spin = Vector3.ZERO
	else:
		res.ball_vel = b.vel

	res.record = ContactRecord.make(tackler, carrier, got_ball, closing, angle, b.pos, s.tick)
	return res

static func _approach_angle(t: PlayerState, c: PlayerState) -> float:
	var to_t := Vector3(t.pos.x - c.pos.x, 0.0, t.pos.z - c.pos.z)
	if to_t.length() < 0.01:
		return 0.0
	return absf(wrapf(atan2(to_t.z, to_t.x) - c.facing, -PI, PI))

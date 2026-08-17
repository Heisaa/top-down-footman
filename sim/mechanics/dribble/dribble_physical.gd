class_name DribblePhysical
extends DribbleResolver

## L2 3.7. Push cadence scales with speed: at sprint, a touch every ~2 strides
## pushing the ball 3-4 m ahead; at walking pace, touches every stride at
## 0.5-1 m. close_control sets push-distance error; agility sets how sharply the
## carrier can change the push direction.

func push(ctx: SimContext, pid: int) -> KickImpulse:
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[pid]
	var b := ctx.world.ball
	var r := ctx.rng.stream(RngBank.Stream.DRIBBLE)

	# the push is sized for the run the carrier is making, not the speed they
	# happen to be at when their foot meets the ball
	var vmax := maxf(Locomotion.top_speed(p, cfg), 0.1)
	var speed_frac := clampf(maxf(p.speed(), vmax * p.move_speed_frac * 0.6) / vmax, 0.0, 1.0)
	var push_d: float = lerpf(cfg.f("dribble.push_walk"), cfg.f("dribble.push_sprint"), speed_frac)
	var control := p.attr01(Attributes.A.CLOSE_CONTROL)
	var agility := p.attr01(Attributes.A.AGILITY)

	# the touch a sprinting dribbler plays is long, and they are genuinely
	# vulnerable to an interception on the tick after it
	push_d *= clampf(1.0 + r.randfn(0.0, cfg.f("dribble.error_frac") * (1.2 - control)), 0.35, 2.0)

	var run_dir := p.vel.normalized() if p.speed() > 0.5 else p.facing_vec()
	var to_target := Vector3(p.move_target.x - p.pos.x, 0.0, p.move_target.z - p.pos.z)
	var want_dir := to_target.normalized() if to_target.length() > 0.8 else run_dir
	# agility caps how far the push direction can swing away from the current run
	var max_swing := deg_to_rad(25.0 + 55.0 * agility)
	var delta := wrapf(atan2(want_dir.z, want_dir.x) - atan2(run_dir.z, run_dir.x), -PI, PI)
	var dir := run_dir.rotated(Vector3.UP, clampf(delta, -max_swing, max_swing))
	dir = dir.rotated(Vector3.UP, deg_to_rad(r.randfn(0.0, 5.0 * (1.2 - control))))

	var arrival := clampf(0.4 + speed_frac * 1.4, 0.4, 2.2)
	var v := Ballistics.ground_launch(b.pos, b.pos + dir * push_d, arrival, cfg)
	var quality := StrikeWindow.quality_for_ball(p, b, cfg)
	if quality < 0.4:
		v *= 1.35   # a scuffed push runs away from the carrier
	return KickImpulse.make(v, Vector3.ZERO, quality, quality < 0.4)

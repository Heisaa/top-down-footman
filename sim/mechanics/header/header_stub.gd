class_name HeaderStub
extends HeaderResolver

## L2 2.5: a header impulse toward the aim point with fixed error and power.

func resolve(ctx: SimContext, pid: int, attacking: bool) -> KickImpulse:
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[pid]
	var b := ctx.world.ball
	var r := ctx.rng.stream(RngBank.Stream.HEADER)
	var aim := HeaderResolver.aim_point(ctx, p, attacking)
	var speed := 10.0 if attacking else 12.0
	var v := Ballistics.aimed_launch(b.pos, aim, speed, cfg)
	v = v.rotated(Vector3.UP, deg_to_rad(r.randfn(0.0, 9.0)))
	return KickImpulse.make(v, Vector3.ZERO, 1.0, false)

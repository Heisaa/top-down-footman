class_name DribbleStub
extends DribbleResolver

## L2 2.4: fixed cadence — a push touch at a fixed distance ahead. The carrier
## accelerates onto it via real locomotion.

func push(ctx: SimContext, pid: int) -> KickImpulse:
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[pid]
	var dir := p.vel.normalized() if p.vel.length() > 0.5 else p.facing_vec()
	var to_target := Vector3(p.move_target.x - p.pos.x, 0.0, p.move_target.z - p.pos.z)
	if to_target.length() > 1.0:
		dir = to_target.normalized()
	var push_d: float = cfg.f("stub.dribble_push")
	var v := Ballistics.ground_launch(ctx.world.ball.pos, ctx.world.ball.pos + dir * push_d, 0.6, cfg)
	return KickImpulse.make(v, Vector3.ZERO, 1.0, false)

class_name FirstTouchStub
extends FirstTouchResolver

## L2 2.4: damp ball velocity by a fixed factor and redirect toward the
## receiver's facing. No skill, no directional error.

func resolve(ctx: SimContext, pid: int) -> TouchResult:
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[pid]
	var b := ctx.world.ball
	var out := TouchResult.new()
	var damp: float = cfg.f("stub.first_touch_damp")
	var speed := b.vel.length() * damp
	if b.vel.length() < 2.5:
		speed = maxf(speed, 2.0)
	var dir := p.facing_vec()
	if p.vel.length() > 1.0:
		dir = p.vel.normalized()
	out.vel = dir * speed
	out.vel.y = maxf(0.0, b.vel.y * 0.2)
	out.spin = Vector3.ZERO
	out.quality = 1.0
	out.retained = speed < 6.0
	return out

class_name ShieldReal
extends ShieldResolver

## The penalty is geometric: it applies only when the carrier's body actually sits
## between the defender and the ball, and scales with strength and close control.

func reach_penalty(ctx: SimContext, defender: int, carrier: int) -> float:
	var s := ctx.world
	var d: PlayerState = s.players[defender]
	var c: PlayerState = s.players[carrier]
	var b := s.ball
	var to_ball := Vector3(b.pos.x - d.pos.x, 0.0, b.pos.z - d.pos.z)
	var to_carrier := Vector3(c.pos.x - d.pos.x, 0.0, c.pos.z - d.pos.z)
	var db := to_ball.length()
	var dc := to_carrier.length()
	if db < 0.05 or dc < 0.05 or dc > db + 0.6:
		return 0.0
	var blocked := to_ball.normalized().dot(to_carrier.normalized())
	if blocked < 0.75:
		return 0.0
	var body := 0.5 * c.attr01(Attributes.A.STRENGTH) + 0.5 * c.attr01(Attributes.A.CLOSE_CONTROL)
	return ctx.cfg.f("contest.shield_penalty") * blocked * (0.5 + body)

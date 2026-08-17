class_name DribbleResolver
extends RefCounted

## L2 3.7. Dribbling is a control loop, not a state: the carrier pushes the ball
## ahead and runs onto their own touch. Between touches the ball is loose and can
## be intercepted — that turnover is emergent, not tuned.

func push(_ctx: SimContext, _pid: int) -> KickImpulse:
	push_error("DribbleResolver.push is abstract")
	return KickImpulse.none()

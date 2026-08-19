class_name Pursuit
extends RefCounted

## L3 6.1.1 — where to run for a ball, extracted from `sim/match/decisions.gd`
## unchanged so that the stub and the real off-ball behaviour can both call it.
##
## This is geometry, not judgement: it answers "where does this ball become
## playable for me", never "should I go". That distinction is the whole reason
## the router shrinks in item 6 while this survives it.

## The earliest point on the ball's predicted path this player can get to.
## Chasing the ball's CURRENT position is how a player ends up a metre behind a
## ball that is running away from them, or crossing behind one that is running at
## them.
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

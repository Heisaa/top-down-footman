class_name Perception
extends RefCounted

## L3 6.9 — what a player believes about where everyone else is.
##
## The agent scores its options against believed positions, not true ones. That
## is what produces the through ball played to where a runner was, and the
## marker who loses a man who has already turned; without it every player is
## omniscient and the only errors left are execution errors.
##
## Error model, refreshed once per decision tick per observer:
##
##   sigma    = (0.35 + 0.06 * d) * fov_mult * (1.6 - 0.6 * anticipation01)
##   fov_mult = 1.0 inside +-100 deg of facing, 2.2 outside
##   sigma capped at 4.0 m
##
## Drawn from `Stream.BELIEF`, which exists so that adding a candidate position
## to the off-ball search cannot reshuffle every perception draw in the match
## (INVARIANT 3).
##
## The cache lives on SimContext rather than in a static, because two matches in
## one process must not be able to disturb each other — and because the draw
## count has to be a function of the simulation, not of how many times a caller
## happened to ask.
##
## Cost (6.10.2): ~8 targets per decision, 1.3M draws per match, ~0.4 s. Do NOT
## refresh all 21 targets per observer; that is 3.4M draws for positions nobody
## scored against.

## cos(100 deg), written out because a const has to be a constant expression.
const FOV_COS := -0.17364817766693041
const SIGMA_CAP := 4.0

static func believed_position(ctx: SimContext, observer_id: int, target_id: int) -> Vector3:
	_refresh(ctx, observer_id, target_id)
	return ctx.belief_pos[observer_id * WorldState.PLAYER_COUNT + target_id]

## The same relative error as the position, applied to the velocity: a runner
## believed 2 m behind where they are is also believed to be turning later than
## they are.
static func believed_velocity(ctx: SimContext, observer_id: int, target_id: int) -> Vector3:
	_refresh(ctx, observer_id, target_id)
	return ctx.belief_vel[observer_id * WorldState.PLAYER_COUNT + target_id]

## True position, for the cases that are not perception at all: your own body,
## the ball (which is not a player), and anything a rule decides.
static func sigma_for(observer: PlayerState, target: PlayerState) -> float:
	var to := Vector3(target.pos.x - observer.pos.x, 0.0, target.pos.z - observer.pos.z)
	var d := to.length()
	var fov_mult := 1.0
	if d > 0.001:
		var f := observer.facing_vec()
		if (to.x * f.x + to.z * f.z) / d < FOV_COS:
			fov_mult = 2.2
	var anticipation01 := observer.attr01(Attributes.A.ANTICIPATION)
	return minf((0.35 + 0.06 * d) * fov_mult * (1.6 - 0.6 * anticipation01), SIGMA_CAP)

static func _refresh(ctx: SimContext, observer_id: int, target_id: int) -> void:
	var k := observer_id * WorldState.PLAYER_COUNT + target_id
	var tick := ctx.world.tick
	if ctx.belief_tick[k] == tick:
		return
	var s := ctx.world
	var o: PlayerState = s.players[observer_id]
	var t: PlayerState = s.players[target_id]
	if observer_id == target_id:
		ctx.belief_pos[k] = t.pos
		ctx.belief_vel[k] = t.vel
		ctx.belief_tick[k] = tick
		return
	var sigma := sigma_for(o, t)
	var r := ctx.rng
	# per-axis on the ground plane; height is not believed, because nothing scores
	# against another player's height
	ctx.belief_pos[k] = Vector3(
		t.pos.x + r.gauss(RngBank.Stream.BELIEF, 0.0, sigma),
		t.pos.y,
		t.pos.z + r.gauss(RngBank.Stream.BELIEF, 0.0, sigma))
	# "the same relative error": the fractional error on the position, applied to
	# the velocity. Floored at 1 m so a player standing next to you does not get a
	# perfectly known velocity, and scaled by speed so a stationary player is
	# believed stationary.
	var rel := sigma / maxf(Vector3(t.pos.x - o.pos.x, 0.0, t.pos.z - o.pos.z).length(), 1.0)
	var vs := rel * maxf(t.vel.length(), 1.0)
	ctx.belief_vel[k] = Vector3(
		t.vel.x + r.gauss(RngBank.Stream.BELIEF, 0.0, vs),
		t.vel.y,
		t.vel.z + r.gauss(RngBank.Stream.BELIEF, 0.0, vs))
	ctx.belief_tick[k] = tick

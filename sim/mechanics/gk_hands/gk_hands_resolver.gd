class_name GkHandsResolver
extends RefCounted

## L2 3.9. Catch volume from reach and dive extent; dive initiation gated by
## reflexes against ball flight time. The save rate falls out of geometry rather
## than a probability (in the physical implementation).

func resolve(_ctx: SimContext, _gk: int) -> GkResult:
	push_error("GkHandsResolver.resolve is abstract")
	return GkResult.new()

## Called once per tick for each goalkeeper: sets the extra contact radius the
## collision test uses for a committed dive.
func pre_tick(_ctx: SimContext, _gk: int) -> void:
	pass

## How high a keeper's hands go, over and above a field player's head. Lives here
## rather than in the integrator so the attribute is read by the mechanic that
## owns it (INVARIANT 12).
static func vertical_reach(p: PlayerState) -> float:
	if not p.is_gk:
		return 0.0
	return 0.55 + 0.35 * p.attr01(Attributes.A.REACH)

static func can_handle(ctx: SimContext, gk: int) -> bool:
	var p: PlayerState = ctx.world.players[gk]
	if not p.is_gk or not Pitch.in_penalty_area(p.team, p.pos):
		return false
	# a keeper taking a restart is kicking, not handling
	if p.intent == PlayerState.Intent.RESTART_TAKE or p.intent == PlayerState.Intent.KICK:
		return false
	# and cannot pick the ball straight back up after releasing it
	return ctx.world.tick - p.last_touch_tick > 30

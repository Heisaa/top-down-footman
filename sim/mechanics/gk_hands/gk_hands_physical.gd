class_name GkHandsPhysical
extends GkHandsResolver

## L2 3.9. The save rate falls out of geometry: a keeper genuinely cannot reach a
## well-struck ball from close range, because the dive cannot be initiated inside
## their own reaction time.
##
## Catch / parry / punch is chosen from ball speed and handling. Parry direction
## is the tell: good keepers push wide, weak ones parry into the six-yard box.

func pre_tick(ctx: SimContext, gk: int) -> void:
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[gk]
	var b := ctx.world.ball
	if not Pitch.in_penalty_area(p.team, p.pos):
		p.reach_bonus = 0.0
		return
	if b.vel.length() < 3.0:
		p.reach_bonus = maxf(0.25, p.reach_bonus - 6.0 * SimConfig.DT)
		return
	# is the ball coming at us?
	var to_gk := Vector3(p.pos.x - b.pos.x, 0.0, p.pos.z - b.pos.z)
	var dist := to_gk.length()
	if dist > 22.0 or b.vel.normalized().dot(to_gk.normalized()) < 0.2:
		p.reach_bonus = maxf(0.25, p.reach_bonus - 6.0 * SimConfig.DT)
		return
	var flight := dist / maxf(b.vel.length(), 0.1)
	var reflexes := p.attr01(Attributes.A.REFLEXES)
	var reaction: float = lerpf(cfg.f("gk.reaction_hi"), cfg.f("gk.reaction_lo"), reflexes)
	var usable := flight - reaction
	if usable <= 0.0:
		p.reach_bonus = maxf(0.0, p.reach_bonus - 6.0 * SimConfig.DT)
		return   # struck too well from too close: no dive is possible
	var span: float = cfg.f("gk.dive_span") * (0.75 + 0.5 * p.attr01(Attributes.A.REACH))
	# the dive is committed and stays extended (see the stub for why)
	p.reach_bonus = maxf(p.reach_bonus,
		clampf(span * (usable / 0.45), 0.0, span) * cfg.gk_coverage_mult)

func resolve(ctx: SimContext, gk: int) -> GkResult:
	var cfg := ctx.cfg
	var p: PlayerState = ctx.world.players[gk]
	var b := ctx.world.ball
	var r := ctx.rng.stream(RngBank.Stream.GK)
	var handling := p.attr01(Attributes.A.HANDLING)
	var speed := b.vel.length()

	# how far out on the dive the contact is: a fingertip save holds nothing
	var lateral := Vector3(b.pos.x - p.pos.x, 0.0, b.pos.z - p.pos.z).length()
	var stretch := clampf((lateral - PlayerState.CAPSULE_RADIUS) / maxf(p.reach_bonus, 0.01), 0.0, 1.0)

	var hold_limit: float = cfg.f("gk.hold_speed") * (0.6 + 0.9 * handling) * (1.0 - 0.75 * stretch)
	var clean := speed < hold_limit and b.pos.y < 2.2
	if clean and r.randf() < 0.85 + 0.15 * handling:
		return GkResult.make(GkResult.Action.HOLD, Vector3.ZERO)

	var away := Vector3(Pitch.attack_dir(p.team), 0.0, 0.0)
	# good keepers push the ball wide; weak ones parry back into danger
	var wide := signf(b.pos.z - Pitch.HALF_WIDTH)
	if absf(wide) < 0.01:
		wide = 1.0
	var control := clampf(handling - 0.45 * stretch + r.randfn(0.0, 0.15), 0.0, 1.0)
	var dir := (away * lerpf(0.9, 0.35, control) + Vector3(0.0, 0.0, wide) * lerpf(0.2, 1.3, control)).normalized()
	if b.pos.y > 1.9 or speed > cfg.f("gk.parry_speed") * 1.25:
		# punched clear rather than parried
		var punch := dir * clampf(speed * 0.5 + 6.0, 8.0, 20.0)
		punch.y = 4.0
		return GkResult.make(GkResult.Action.PUNCH, punch)
	var parry := dir * clampf(speed * lerpf(0.55, 0.30, control), 2.5, 14.0)
	parry.y = 0.6
	return GkResult.make(GkResult.Action.PARRY, parry)

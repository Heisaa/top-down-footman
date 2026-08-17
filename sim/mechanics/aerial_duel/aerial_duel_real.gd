class_name AerialDuelReal
extends AerialDuelResolver

## Winner is whoever's head reaches the ball soonest at sufficient height:
## jumping, timing relative to ball arrival, and standing position. strength
## biases contested jumps by displacing the weaker player's takeoff slightly.

func contest(ctx: SimContext, candidates: PackedInt32Array) -> Dictionary:
	var s := ctx.world
	var b := s.ball
	var best := -1
	var best_score := -1e9
	var scores := {}
	for i in candidates:
		var p: PlayerState = s.players[i]
		var reach_h := PlayerState.CAPSULE_HEIGHT + p.head_height + 0.35 * p.attr01(Attributes.A.JUMPING)
		var height_deficit := maxf(0.0, b.pos.y - reach_h)
		var dist := Vector3(b.pos.x - p.pos.x, 0.0, b.pos.z - p.pos.z).length()
		var timing := 1.0 - clampf(absf(p.jump_vy) / 4.0, 0.0, 1.0) if p.jump_t > 0.0 else 0.45
		var sc := 1.6 * timing \
			+ 0.9 * p.attr01(Attributes.A.JUMPING) \
			+ 0.5 * p.attr01(Attributes.A.STRENGTH) \
			+ 0.4 * p.attr01(Attributes.A.COMMAND_OF_AREA) * (1.0 if p.is_gk else 0.0) \
			- 1.5 * height_deficit - 0.8 * dist
		sc += ctx.rng.gauss(RngBank.Stream.DUEL, 0.0, 0.18)
		scores[i] = sc
		if sc > best_score:
			best_score = sc
			best = i
	var weak := PackedInt32Array()
	for i in candidates:
		if i == best:
			continue
		if float(scores[i]) > best_score - 0.35 and ctx.rng.chance(RngBank.Stream.DUEL, 0.35):
			weak.append(i)
	return {"winner": best, "weak": weak}

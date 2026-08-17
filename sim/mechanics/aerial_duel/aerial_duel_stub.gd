class_name AerialDuelStub
extends AerialDuelResolver

## L2 2.5: highest sampled score gets the header impulse; others miss cleanly.

func contest(ctx: SimContext, candidates: PackedInt32Array) -> Dictionary:
	var best := -1
	var best_score := -1e9
	var r := ctx.rng.stream(RngBank.Stream.DUEL)
	for i in candidates:
		var sc := r.randf()
		if sc > best_score:
			best_score = sc
			best = i
	return {"winner": best, "weak": PackedInt32Array()}

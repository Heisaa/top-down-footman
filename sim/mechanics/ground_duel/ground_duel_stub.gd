class_name GroundDuelStub
extends GroundDuelResolver

## L2 2.5: weighted coin flip.

func resolve(ctx: SimContext, a: int, b: int) -> int:
	return a if ctx.rng.chance(RngBank.Stream.DUEL, 0.5) else b

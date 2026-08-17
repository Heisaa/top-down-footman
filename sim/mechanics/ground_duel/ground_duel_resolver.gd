class_name GroundDuelResolver
extends RefCounted

## Two opponents contesting the same ball at their feet inside one tick. The
## winner gets the clean contact; the loser is displaced.

func resolve(_ctx: SimContext, _a: int, _b: int) -> int:
	return _a

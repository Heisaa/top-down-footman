class_name ShieldResolver
extends RefCounted

## L2 4.5. Not a mechanic so much as a consequence: a carrier who keeps their body
## between opponent and ball makes the opponent's Reach to the ball longer. No
## shielding state, no special case.

func reach_penalty(_ctx: SimContext, _defender: int, _carrier: int) -> float:
	return 0.0

class_name AerialDuelResolver
extends RefCounted

## L2 4.6. Contest at the header contact volume (3.8). Losers should still
## sometimes get a weak contact rather than missing cleanly, since flick-ons and
## partial clearances are a real source of second balls.

func contest(_ctx: SimContext, _candidates: PackedInt32Array) -> Dictionary:
	return {"winner": -1, "weak": PackedInt32Array()}

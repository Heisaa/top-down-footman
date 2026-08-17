class_name FoulRule
extends RefCounted

## Consumes ContactRecord (4.9) and nothing else.

func judge(_ctx: SimContext, _rec: ContactRecord) -> FoulDecision:
	return FoulDecision.no_foul()

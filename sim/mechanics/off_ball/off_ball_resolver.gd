class_name OffBallResolver
extends RefCounted

## Item 6 owns the real version (marking, tracking runners, pressing, cover and
## balance, runs in behind). Until then only the stub exists — and per
## INVARIANT 6 the stub survives that replacement.

func update(_ctx: SimContext, _pid: int) -> void:
	pass

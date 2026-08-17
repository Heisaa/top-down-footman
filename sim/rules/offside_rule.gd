class_name OffsideRule
extends RefCounted

## Interface. The stub does nothing (offside is deferred by 2.7); the real
## implementation is the two-stage law in 5.2.

func on_kick(_ctx: SimContext, _kicker: int, _intent: KickIntent) -> void:
	pass

func adjudicate(_ctx: SimContext, _toucher: int) -> void:
	pass

func reset() -> void:
	pass

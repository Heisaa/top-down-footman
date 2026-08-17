class_name RestartCrude
extends RestartRule

## L2 2.7 — the crude but TOTAL restart handler. Its only job is that no match can
## ever deadlock: everyone jogs to a slot, the nearest player takes it, and play
## resumes on a timer. Item 5 replaces it with real choreography, and this stays
## behind the interface (INVARIANT 6).

func setup(ctx: SimContext, kind: int, team: int, pos: Vector3, reason: String) -> void:
	_begin(ctx, kind, team, pos, reason, false)

func update(ctx: SimContext) -> void:
	_drive_players(ctx, 1.0, false)
	_try_resume(ctx, false)

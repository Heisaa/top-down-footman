class_name OffsideSnapshot
extends RefCounted

## L2 5.2. Captured at the kick instant, adjudicated later — because the law is
## two-stage.

var offside_players: PackedInt32Array = PackedInt32Array()
var taken_at_tick: int = -1
var pass_id: int = -1
var team: int = -1

func has(pid: int) -> bool:
	return offside_players.has(pid)

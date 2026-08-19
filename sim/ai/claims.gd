class_name Claims
extends RefCounted

## L3 6.6.5 — one attacker per zone.
##
## The pitch is split into 5 vertical channels x 3 thirds = 15 zones, in
## attack-normalised coordinates so the same code serves both teams. A zone is
## claimed by the first player, in ascending id order, whose best candidate falls
## in it; anyone whose zone is already claimed re-scores without candidates there.
##
## Ascending id is not fair — the lowest-numbered striker wins ties forever — and
## that is the correct trade at this scale: deterministic, one line, and full
## multi-agent coordination is explicitly out of scope. If it reads badly the fix
## is a per-zone role affinity in the SCORE, not a dynamic priority here.

const CHANNELS := 5
const THIRDS := 3
const ZONE_COUNT := CHANNELS * THIRDS

var _by_zone: PackedInt32Array = PackedInt32Array()

func _init() -> void:
	_by_zone.resize(ZONE_COUNT)
	_by_zone.fill(-1)

## Rebuilt on the assignment tick (`tick % 60 == 0`), never opportunistically:
## anything one player's decision writes that another reads in the same tick has
## to be built on a fixed phase, or the result depends on decision order (6.1.3).
func reset() -> void:
	_by_zone.fill(-1)

static func zone_of(pos: Vector3, attacking_team: int) -> int:
	var x := pos.x if attacking_team == 0 else Pitch.LENGTH - pos.x
	var z := pos.z if attacking_team == 0 else Pitch.WIDTH - pos.z
	var third := clampi(int(x / (Pitch.LENGTH / float(THIRDS))), 0, THIRDS - 1)
	var channel := clampi(int(z / (Pitch.WIDTH / float(CHANNELS))), 0, CHANNELS - 1)
	return third * CHANNELS + channel

func holder_of(zone: int) -> int:
	return _by_zone[zone] if zone >= 0 and zone < ZONE_COUNT else -1

func is_free(zone: int, pid: int) -> bool:
	var h := holder_of(zone)
	return h < 0 or h == pid

## Returns true if the claim was taken (or already held by this player).
func claim(zone: int, pid: int) -> bool:
	if zone < 0 or zone >= ZONE_COUNT:
		return false
	if _by_zone[zone] < 0:
		_by_zone[zone] = pid
		return true
	return _by_zone[zone] == pid

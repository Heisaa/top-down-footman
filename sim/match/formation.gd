class_name Formation
extends RefCounted

## Placeholder 4-4-2 slots. Item 7 replaces this with a soft positional field;
## until then it is only what the off-ball stub springs toward (L2 2.6).

const SLOTS: Array[Vector2] = [
	Vector2(5.0, 34.0),                                    # GK
	Vector2(20.0, 12.0), Vector2(18.0, 27.0), Vector2(18.0, 41.0), Vector2(20.0, 56.0),
	Vector2(40.0, 12.0), Vector2(38.0, 27.0), Vector2(38.0, 41.0), Vector2(40.0, 56.0),
	Vector2(58.0, 27.0), Vector2(58.0, 41.0),
]

const ROLES: PackedInt32Array = [
	PlayerState.Role.GK,
	PlayerState.Role.DEF, PlayerState.Role.DEF, PlayerState.Role.DEF, PlayerState.Role.DEF,
	PlayerState.Role.MID, PlayerState.Role.MID, PlayerState.Role.MID, PlayerState.Role.MID,
	PlayerState.Role.FWD, PlayerState.Role.FWD,
]

static func slot_for(team: int, index_in_team: int) -> Vector3:
	var s: Vector2 = SLOTS[index_in_team]
	if team == 0:
		return Vector3(s.x, 0.0, s.y)
	return Vector3(Pitch.LENGTH - s.x, 0.0, Pitch.WIDTH - s.y)

static func role_for(index_in_team: int) -> int:
	return ROLES[index_in_team]

## Kickoff positions: everyone in their own half, two players on the centre spot.
static func kickoff_position(team: int, index_in_team: int, taking: bool) -> Vector3:
	var slot := slot_for(team, index_in_team)
	var dir := Pitch.attack_dir(team)
	var x := slot.x - dir * 8.0
	if team == 0:
		x = minf(x, Pitch.HALF_LENGTH - 1.0)
	else:
		x = maxf(x, Pitch.HALF_LENGTH + 1.0)
	if taking and index_in_team == 9:
		return Vector3(Pitch.HALF_LENGTH - dir * 0.6, 0.0, Pitch.HALF_WIDTH - 0.4)
	if taking and index_in_team == 10:
		return Vector3(Pitch.HALF_LENGTH - dir * 1.8, 0.0, Pitch.HALF_WIDTH + 1.2)
	return Vector3(x, 0.0, slot.z)

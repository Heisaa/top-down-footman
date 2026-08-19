class_name Assignment
extends RefCounted

## L3 6.7.2 — who marks whom.
##
## The assignment is coordinated, not scored per player: scoring it per player
## puts two defenders on one striker and nobody on the other. Greedy over all
## 11 x 11 pairs, cheapest first, rebuilt once a second for each team.
##
## Determinism (INVARIANT 2 / 6.1.3): pairs are sorted by cost, then defender id,
## then attacker id — never by arrival order, never by a comparator that can tie.
## The rebuild runs on a fixed tick phase BEFORE any player decides, so no
## player's decision can read a half-built assignment.

const REBUILD_PERIOD := 60          # ticks; 1 s
## Role mismatch cost, in seconds of Reach time (6.7.2). Zero until item 7's role
## table exists, at which point a centre-back stops being assignable to a winger
## 40 m away because the cost says so, not because a rule forbids it.
const ROLE_PENALTY := 2.0

## defender id -> opponent id, -1 for a free defender. Indexed by player id, so
## it is a full 22-length array with the other team's entries left at -1.
static func rebuild(s: WorldState, team: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(WorldState.PLAYER_COUNT)
	out.fill(-1)

	var defenders := PackedInt32Array()
	var attackers := PackedInt32Array()
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		if p.is_gk or p.sent_off:
			continue
		if p.team == team:
			defenders.append(i)
		else:
			attackers.append(i)
	if defenders.is_empty() or attackers.is_empty():
		return out

	# cost, defender, attacker — one flat array of triples keeps the sort cheap
	var pairs: Array = []
	for d in defenders:
		var pd: PlayerState = s.players[d]
		for a in attackers:
			var pa: PlayerState = s.players[a]
			var cost := Reach.time_to_point_cached(d, pa.pos) + role_penalty(pd.role, pa.role)
			pairs.append([cost, d, a])
	pairs.sort_custom(_cheaper)

	var taken_d := {}
	var taken_a := {}
	for pair in pairs:
		var d2: int = pair[1]
		var a2: int = pair[2]
		if taken_d.has(d2) or taken_a.has(a2):
			continue
		taken_d[d2] = true
		taken_a[a2] = true
		out[d2] = a2
	return out

## A defender marks the line in front of them for free, one line away at a cost,
## two lines away at twice that. Item 7's role table (7.7) replaces this with the
## real thing; until then the ordering is right even if the magnitudes are crude.
static func role_penalty(defender_role: int, attacker_role: int) -> float:
	var want := PlayerState.Role.FWD
	match defender_role:
		PlayerState.Role.DEF:
			want = PlayerState.Role.FWD
		PlayerState.Role.MID:
			want = PlayerState.Role.MID
		_:
			want = PlayerState.Role.DEF
	return ROLE_PENALTY * absf(float(want) - float(attacker_role))

## Sorting by (cost, defender, attacker). The id tie-breaks are not decoration:
## two pairs with the same cost is not a rare case when players start symmetric,
## and a comparator that ties there makes the whole match order-dependent.
static func _cheaper(x: Array, y: Array) -> bool:
	if x[0] != y[0]:
		return x[0] < y[0]
	if x[1] != y[1]:
		return x[1] < y[1]
	return x[2] < y[2]

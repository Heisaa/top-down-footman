class_name Pressure
extends RefCounted

## L2 4.7 — computed once per tick into a scratch buffer, consumed by the kick
## model (3.5) and by decisions (item 6). One definition, one computation.

static var _p: PackedFloat32Array = PackedFloat32Array()
## Packed mirror of the fields this loop needs (1.10, lever 2): the O(n^2) inner
## loop reads floats out of one buffer instead of walking object properties.
const F := 7   # x, z, vx, vz, cos(facing), sin(facing), team
static var _buf: PackedFloat32Array = PackedFloat32Array()

static func rebuild(s: WorldState, cfg: SimConfig) -> void:
	if _p.size() != WorldState.PLAYER_COUNT:
		_p.resize(WorldState.PLAYER_COUNT)
	var radius := cfg.pressure_radius
	for i in range(WorldState.PLAYER_COUNT):
		_p[i] = 0.0
	if _buf.size() != WorldState.PLAYER_COUNT * F:
		_buf.resize(WorldState.PLAYER_COUNT * F)
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		var o := i * F
		_buf[o] = p.pos.x
		_buf[o + 1] = p.pos.z
		_buf[o + 2] = p.vel.x
		_buf[o + 3] = p.vel.z
		_buf[o + 4] = cos(p.facing)
		_buf[o + 5] = sin(p.facing)
		_buf[o + 6] = float(p.team)
	var r2 := radius * radius
	for i in s.active_ids:
		var oi := i * F
		var px := _buf[oi]
		var pz := _buf[oi + 1]
		var fx := _buf[oi + 4]
		var fz := _buf[oi + 5]
		var team := _buf[oi + 6]
		var acc := 0.0
		for j in s.active_ids:
			var oj := j * F
			if _buf[oj + 6] == team:
				continue
			var dx := _buf[oj] - px
			var dz := _buf[oj + 1] - pz
			var d2 := dx * dx + dz * dz
			if d2 > r2:
				continue
			var d := sqrt(d2)
			var near := 1.0 - d / radius
			# closing speed and angle: pressure from behind is worse than in front
			var inv := 1.0 / maxf(d, 0.05)
			var to_x := dx * inv
			var to_z := dz * inv
			var closing := maxf(0.0, -(_buf[oj + 2] * to_x + _buf[oj + 3] * to_z))
			var facing_dot := fx * to_x + fz * to_z
			var behind := 1.0 + 0.55 * (1.0 - facing_dot) * 0.5
			acc += near * near * behind * (1.0 + 0.10 * closing)
		_p[i] = clampf(acc, 0.0, 1.0)

static func on(player_id: int) -> float:
	if _p.size() != WorldState.PLAYER_COUNT:
		return 0.0
	return _p[player_id]

## The pressure a player of `team` WOULD be under standing at `pos` — the same
## definition as the per-player field above, which is what the belief tables are
## stored against (6.2.3), evaluated at a hypothetical point.
##
## The facing and closing terms are dropped deliberately. A candidate position has
## no facing yet, and borrowing the mover's current facing would score the same
## square differently depending on which way they happen to be looking, which is
## not a property of the square.
static func at(pos: Vector3, team: int, s: WorldState, cfg: SimConfig) -> float:
	var radius := cfg.pressure_radius
	var r2 := radius * radius
	var acc := 0.0
	for j in s.active_ids:
		var o: PlayerState = s.players[j]
		if o.team == team:
			continue
		var dx := o.pos.x - pos.x
		var dz := o.pos.z - pos.z
		var d2 := dx * dx + dz * dz
		if d2 > r2:
			continue
		var near := 1.0 - sqrt(d2) / radius
		acc += near * near
	return clampf(acc, 0.0, 1.0)

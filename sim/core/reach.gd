class_name Reach
extends RefCounted

## L2 4.1 — the most-called function in the sim. Two properties it must have:
## conservative (may overestimate, never underestimate) and cheap (closed form,
## no iteration).
##
## Factored, not per-query: the expensive half depends only on the player, so
## envelopes are rebuilt once per decision tick into a scratch buffer and every
## subsequent query collapses to a few flops.

const FIELDS := 8   # px, pz, vx, vz, vmax, amax, lat_cap, agility
const MAX_PLAYERS := 22

static var _env: PackedFloat32Array = PackedFloat32Array()
static var _built_tick: int = -1

static func _ensure() -> void:
	if _env.size() != MAX_PLAYERS * FIELDS:
		_env.resize(MAX_PLAYERS * FIELDS)

static func rebuild_envelopes(s: WorldState, cfg: SimConfig) -> void:
	_ensure()
	var lat := cfg.lat_cap
	for i in range(WorldState.PLAYER_COUNT):
		var p: PlayerState = s.players[i]
		var o := i * FIELDS
		_env[o + 0] = p.pos.x
		_env[o + 1] = p.pos.z
		_env[o + 2] = p.vel.x
		_env[o + 3] = p.vel.z
		_env[o + 4] = Locomotion.top_speed(p, cfg)
		_env[o + 5] = Locomotion.accel_max(p, cfg)
		_env[o + 6] = lat
		_env[o + 7] = p.attr01(Attributes.A.AGILITY)
	_built_tick = s.tick

## Exact form, used when no envelope has been built (or for a hypothetical player).
static func time_to_point(p: PlayerState, target: Vector3, cfg: SimConfig) -> float:
	return _solve(p.pos.x, p.pos.z, p.vel.x, p.vel.z,
		Locomotion.top_speed(p, cfg), Locomotion.accel_max(p, cfg),
		cfg.lat_cap, p.attr01(Attributes.A.AGILITY),
		target.x, target.z)

## Cached form — identical answer, ~0.1 us.
static func time_to_point_cached(pid: int, target: Vector3) -> float:
	_ensure()
	var o := pid * FIELDS
	return _solve(_env[o + 0], _env[o + 1], _env[o + 2], _env[o + 3],
		_env[o + 4], _env[o + 5], _env[o + 6], _env[o + 7], target.x, target.z)

static func reachable_by(pid: int, point: Vector3, t: float) -> bool:
	return time_to_point_cached(pid, point) <= t

static func _solve(px: float, pz: float, vx: float, vz: float,
		vmax: float, amax: float, lat_cap: float, agility: float,
		tx: float, tz: float) -> float:
	var dx := tx - px
	var dz := tz - pz
	var dist := sqrt(dx * dx + dz * dz)
	if dist < 0.05:
		return 0.0
	var inv := 1.0 / dist
	var ux := dx * inv
	var uz := dz * inv
	var v_par := vx * ux + vz * uz
	var perp_x := vx - v_par * ux
	var perp_z := vz - v_par * uz
	var v_perp := sqrt(perp_x * perp_x + perp_z * perp_z)

	# Killing lateral velocity is bounded by the lateral acceleration cap: this is
	# what makes a sprinting player genuinely far from a point behind them (3.3).
	# The cost scales with how much the direction actually has to change — a
	# runner adjusting by ten degrees pays almost nothing, one turning back pays
	# the full price.
	var speed := sqrt(vx * vx + vz * vz)
	var cos_turn := (v_par / speed) if speed > 0.2 else 1.0
	var turn := (v_perp / maxf(lat_cap, 0.5)) * clampf((1.0 - cos_turn) * 0.5, 0.0, 1.0)
	turn *= 1.15 - 0.30 * agility
	if v_par < 0.0:
		turn += -v_par / 6.0    # must brake before advancing

	var v0 := maxf(v_par, 0.0)
	var tau := vmax / maxf(amax, 0.5)
	# x(t) = vmax*t - (vmax-v0)*tau*(1-e^{-t/tau}); take the max of the two limits,
	# which brackets the true root from above at both ends.
	var t_asym := (dist + (vmax - v0) * tau) / vmax
	var a := (vmax - v0) / (2.0 * tau)
	var t_quad := 0.0
	if a <= 0.0001:
		t_quad = dist / maxf(v0, 0.1)
	else:
		t_quad = (-v0 + sqrt(v0 * v0 + 4.0 * a * dist)) / (2.0 * a)
	return turn + maxf(t_asym, t_quad)

## Earliest point on the ball's predicted path this player can get to in time.
## Reads the per-tick BallPath cache: the path is the same for every player, so
## integrating it per query was the single largest avoidable cost (1.10).
## `max_height` is what makes this a useful target rather than a trap: the first
## point a player can REACH is often a point where the ball is three metres in the
## air, and running to stand under a ball that is still climbing is how a player
## ends up jogging backwards and forwards under a cross.
static func can_intercept(p: PlayerState, _b: BallState, horizon: float, cfg: SimConfig,
		reaction: float = 0.0, max_height: float = 1.35) -> InterceptSolution:
	var sol := InterceptSolution.new()
	var n := BallPath.count()
	# Straight-line-at-top-speed is a strict lower bound on time_to_point (which
	# adds a turning cost and an acceleration curve on top), so a sample it rules
	# out cannot be reachable. Same answers, most of the solves skipped.
	var vmax := Locomotion.top_speed(p, cfg)
	var px := p.pos.x
	var pz := p.pos.z
	for k in range(n):
		var t := BallPath.time_at(k)
		if t > horizon:
			break
		var pos := BallPath.point_at(k)
		if pos.y > max_height:
			continue    # not playable from the ground at that height
		var dx := pos.x - px
		var dz := pos.z - pz
		var budget := (t - reaction) * vmax
		if budget <= 0.0 or dx * dx + dz * dz > budget * budget:
			continue
		var need := time_to_point(p, pos, cfg) + reaction
		if need <= t:
			sol.ok = true
			sol.point = pos
			sol.ball_time = t
			sol.player_time = need
			sol.margin = t - need
			return sol
	return sol

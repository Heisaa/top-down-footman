class_name RngBank
extends RefCounted

## INVARIANT 2/3: never call global randf()/randi(); one independent generator
## per subsystem, seeded from hash(match_seed, stream_id), so adding a draw to one
## subsystem leaves every other subsystem bit-identical across a paired run.

enum Stream {
	LOCOMOTION, KICK_ERROR, FIRST_TOUCH, DRIBBLE, HEADER, GK,
	INTERCEPTION, TACKLE, DUEL, LOOSE_BALL, DEFLECTION,
	REFEREE, DECISION, SCENARIO, SETUP,
	# L3 6.9. APPENDED, never inserted: seeds are _mix(match_seed, index), so
	# adding to the end leaves every existing stream's seed untouched and the
	# item-5 reference reproducible. Perception error and option noise are
	# different subsystems and must not share a generator (INVARIANT 3), or
	# adding a candidate position to 6.6 reshuffles every perception draw in the
	# match.
	BELIEF, OFF_BALL,
}

const STREAM_COUNT := 17

var match_seed: int = 0
var _streams: Array[RandomNumberGenerator] = []

func _init(match_seed_: int = 0) -> void:
	match_seed = match_seed_
	_streams.resize(STREAM_COUNT)
	for i in range(STREAM_COUNT):
		var r := RandomNumberGenerator.new()
		r.seed = _mix(match_seed_, i)
		_streams[i] = r

func stream(s: int) -> RandomNumberGenerator:
	return _streams[s]

func reseed(match_seed_: int) -> void:
	match_seed = match_seed_
	for i in range(STREAM_COUNT):
		_streams[i].seed = _mix(match_seed_, i)
		_streams[i].state = _streams[i].seed

## Gaussian draw on a named stream.
func gauss(s: int, mean: float, sd: float) -> float:
	return _streams[s].randfn(mean, sd)

func uniform(s: int, lo: float, hi: float) -> float:
	return _streams[s].randf_range(lo, hi)

func chance(s: int, p: float) -> bool:
	return _streams[s].randf() < p

## Uniform point inside a box — used by scenario jitter.
func jitter(s: int, half_extents: Vector3) -> Vector3:
	var r := _streams[s]
	return Vector3(
		r.randf_range(-half_extents.x, half_extents.x),
		r.randf_range(-half_extents.y, half_extents.y),
		r.randf_range(-half_extents.z, half_extents.z))

static func _mix(a: int, b: int) -> int:
	# splitmix64-style avalanche; GDScript ints are 64-bit and wrap on overflow.
	# splitmix64 constants, written signed because GDScript ints are int64
	const GOLDEN := -7046029254386353131      # 0x9E3779B97F4A7C15
	const MIX_A := -4658895280553007687       # 0xBF58476D1CE4E5B9
	const MIX_B := -7723592293110705685       # 0x94D049BB133111EB
	var x := a * GOLDEN + (b + 1) * MIX_A
	x = (x ^ (x >> 30)) * MIX_A
	x = (x ^ (x >> 27)) * MIX_B
	x = x ^ (x >> 31)
	return absi(x)

## Trial seeds: hash(seed_base, spec_id, trial_index) — adding trials to a scenario
## does not change the trials already there (L3 1.7.5).
static func trial_seed(seed_base: int, spec_id: String, trial_index: int) -> int:
	return absi(_mix(_mix(seed_base, hash(spec_id)), trial_index))

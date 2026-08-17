class_name BallPath
extends RefCounted

## Per-tick cache of the ball's predicted free path (1.10, lever 6).
##
## Every agent evaluating an interception asks the same question about the same
## ball, so the path is integrated once per tick into a scratch buffer instead of
## once per query. This is a pure cache: the samples come from the same
## BallPhysics.predict_step the live integrator uses, so it changes no output.

const STEP := 4.0 / 60.0        # sample every 4 base ticks
const SAMPLES := 48             # ~3.2 s of lookahead

static var _pos: PackedFloat32Array = PackedFloat32Array()
static var _built_tick: int = -1
static var _count: int = 0

static func rebuild(ctx: SimContext) -> void:
	if _pos.size() != SAMPLES * 3:
		_pos.resize(SAMPLES * 3)
	var b := ctx.world.ball
	var pos := b.pos
	var vel := b.vel
	var spin := b.spin
	_count = 0
	var radius := ctx.cfg.ball_radius
	for i in range(SAMPLES):
		var r := BallPhysics.predict_step(pos, vel, spin, STEP, ctx.cfg)
		pos = r[0]
		vel = r[1]
		spin = r[2]
		_pos[i * 3 + 0] = pos.x
		_pos[i * 3 + 1] = pos.y
		_pos[i * 3 + 2] = pos.z
		_count += 1
		if not Pitch.inside_pitch(pos):
			break
		# A ball at rest stays at rest, so the remaining samples are this sample.
		# Filling them costs nothing and integrating them costs the whole loop —
		# and a dead-still ball is a large share of a match.
		if vel.length_squared() < 0.0004 and pos.y <= radius + 0.002:
			for j in range(i + 1, SAMPLES):
				_pos[j * 3 + 0] = pos.x
				_pos[j * 3 + 1] = pos.y
				_pos[j * 3 + 2] = pos.z
				_count += 1
			break
	_built_tick = ctx.world.tick

static func count() -> int:
	return _count

static func time_at(i: int) -> float:
	return float(i + 1) * STEP

static func point_at(i: int) -> Vector3:
	return Vector3(_pos[i * 3 + 0], _pos[i * 3 + 1], _pos[i * 3 + 2])

class_name GroundRollTable
extends RefCounted

## How far a ground ball travels before decaying to a given speed.
##
## Replaces a 12-step bisection over a re-simulated trajectory inside every kick
## solve — which was the most expensive call on the kick path — with one table
## built per config from BallPhysics.predict_step, so it cannot disagree with the
## integrator.
##
## The decay is NOT a function of speed alone: a freshly struck ball skids (and
## decelerates at ~mu*g) until it spins up to rolling (~C_rr*g). So the table is
## indexed by LAUNCH speed, each row integrated from a fresh zero-spin launch,
## which is exactly the state a kick produces.

const MAX_LAUNCH := 40.0
const U_BINS := 160                 # 0.25 m/s resolution
const MAX_ARRIVAL := 26.0
const W_BINS := 52                  # 0.5 m/s resolution

static var _key: String = ""
static var _dist: PackedFloat32Array = PackedFloat32Array()

static func _ensure(cfg: SimConfig) -> void:
	var key := "%f|%f|%f|%f|%f|%f" % [cfg.f("ball.rolling_resistance"), cfg.f("ball.friction_ground"),
		cfg.f("ball.gravity"), cfg.f("ball.drag_cd"), cfg.f("ball.radius"), cfg.f("ball.area")]
	if key == _key and _dist.size() == (U_BINS + 1) * (W_BINS + 1):
		return
	_key = key
	_dist.resize((U_BINS + 1) * (W_BINS + 1))
	var dt := 1.0 / 240.0
	for ub in range(U_BINS + 1):
		var u := float(ub) * (MAX_LAUNCH / float(U_BINS))
		var pos := Vector3(0.0, cfg.f("ball.radius"), 0.0)
		var vel := Vector3(u, 0.0, 0.0)
		var spin := Vector3.ZERO
		var wb := W_BINS
		# record the distance at which the ball's speed first drops to each arrival bin
		while wb >= 0 and float(wb) * (MAX_ARRIVAL / float(W_BINS)) >= u:
			_dist[ub * (W_BINS + 1) + wb] = 0.0
			wb -= 1
		var t := 0.0
		while wb >= 0 and t < 12.0:
			var r := BallPhysics.predict_step(pos, vel, spin, dt, cfg)
			pos = r[0]
			vel = r[1]
			spin = r[2]
			t += dt
			var sp := vel.length()
			while wb >= 0 and sp <= float(wb) * (MAX_ARRIVAL / float(W_BINS)):
				_dist[ub * (W_BINS + 1) + wb] = pos.x
				wb -= 1
			if sp <= 0.001:
				break
		while wb >= 0:
			_dist[ub * (W_BINS + 1) + wb] = pos.x
			wb -= 1

## Distance covered by a ball launched at `u` before it decays to `w`.
static func distance(cfg: SimConfig, u: float, w: float) -> float:
	_ensure(cfg)
	var uf := clampf(u, 0.0, MAX_LAUNCH) / MAX_LAUNCH * float(U_BINS)
	var wf := clampf(w, 0.0, MAX_ARRIVAL) / MAX_ARRIVAL * float(W_BINS)
	var ui := mini(int(uf), U_BINS - 1)
	var wi := mini(int(wf), W_BINS - 1)
	var uu := uf - float(ui)
	var ww := wf - float(wi)
	var d00: float = _dist[ui * (W_BINS + 1) + wi]
	var d01: float = _dist[ui * (W_BINS + 1) + wi + 1]
	var d10: float = _dist[(ui + 1) * (W_BINS + 1) + wi]
	var d11: float = _dist[(ui + 1) * (W_BINS + 1) + wi + 1]
	return lerpf(lerpf(d00, d01, ww), lerpf(d10, d11, ww), uu)

## Inverse: the launch speed that covers `dist` and arrives at about `w`.
static func launch_speed(cfg: SimConfig, dist: float, w: float) -> float:
	_ensure(cfg)
	var lo := 0
	var hi := U_BINS
	while lo + 1 < hi:
		var mid := (lo + hi) / 2
		if distance(cfg, float(mid) * (MAX_LAUNCH / float(U_BINS)), w) < dist:
			lo = mid
		else:
			hi = mid
	var d_lo := distance(cfg, float(lo) * (MAX_LAUNCH / float(U_BINS)), w)
	var d_hi := distance(cfg, float(hi) * (MAX_LAUNCH / float(U_BINS)), w)
	var span := d_hi - d_lo
	var frac := 0.0 if span < 1e-6 else clampf((dist - d_lo) / span, 0.0, 1.0)
	return (float(lo) + frac) * (MAX_LAUNCH / float(U_BINS))

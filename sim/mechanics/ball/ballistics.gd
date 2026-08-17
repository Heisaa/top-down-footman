class_name Ballistics
extends RefCounted

## Solves launch velocities against the real integrator (BallPhysics.predict_step),
## so a solved trajectory and a flown trajectory agree.
##
## Used two ways:
##   - stub kick (2.2): sample where the ball should END UP, then solve backwards
##     for the impulse that realises it. The ball is never teleported.
##   - physical kick (3.5): solve the intended launch, then perturb it with error.

## Launch velocity for a ground pass covering `from -> to`, arriving at roughly
## `arrival_speed` m/s.
static func ground_launch(from: Vector3, to: Vector3, arrival_speed: float, cfg: SimConfig) -> Vector3:
	var d := Vector2(to.x - from.x, to.z - from.z)
	var dist := d.length()
	if dist < 0.2:
		return Vector3.ZERO
	var dir := d / dist
	var u := GroundRollTable.launch_speed(cfg, dist, maxf(arrival_speed, 0.5))
	u = minf(u, cfg.f("kick.max_speed"))
	return Vector3(dir.x * u, 0.0, dir.y * u)

## Launch velocity for a lofted ball landing near `to` after roughly `hang` seconds.
static func lofted_launch(from: Vector3, to: Vector3, hang: float, cfg: SimConfig) -> Vector3:
	var d := Vector2(to.x - from.x, to.z - from.z)
	var dist := d.length()
	if dist < 0.2:
		return Vector3(0.0, 4.0, 0.0)
	var dir := d / dist
	var g: float = cfg.f("ball.gravity")
	var t := clampf(hang, 0.6, 3.2)
	var vh := dist / t
	var vy := 0.5 * g * t + (to.y - from.y) / t
	# two correction passes against the real integrator (drag shortens the flight)
	for k in range(2):
		var land := predict_landing(from, Vector3(dir.x * vh, vy, dir.y * vh), Vector3.ZERO, cfg)
		var got := Vector2(land.x - from.x, land.z - from.z).length()
		if got < 0.5:
			break
		var ratio := clampf(dist / got, 0.6, 1.8)
		vh *= ratio
		vy *= sqrt(ratio)
	return Vector3(dir.x * vh, vy, dir.y * vh)

## Direct strike at a 3-D aim point (shots, clearances) at a chosen speed.
static func aimed_launch(from: Vector3, aim: Vector3, speed: float, cfg: SimConfig) -> Vector3:
	var d := aim - from
	var flat := Vector2(d.x, d.z)
	var dist := flat.length()
	if dist < 0.2:
		return Vector3(0.0, 0.0, 0.0)
	var t := dist / maxf(speed, 1.0)
	var g: float = cfg.f("ball.gravity")
	# lift to arrive at the aim height, plus a drag allowance
	var vy := (d.y + 0.5 * g * t * t) / t
	var dir := flat / dist
	var vh := dist / t * 1.06
	return Vector3(dir.x * vh, vy, dir.y * vh)

## Where a free ball first meets the ground.
static func predict_landing(pos: Vector3, vel: Vector3, spin: Vector3, cfg: SimConfig,
		max_t: float = 4.0) -> Vector3:
	var p := pos
	var v := vel
	var s := spin
	var dt := 1.0 / 120.0
	var t := 0.0
	var r: float = cfg.f("ball.radius")
	while t < max_t:
		var res := BallPhysics.predict_step(p, v, s, dt, cfg)
		var np: Vector3 = res[0]
		if np.y <= r + 0.001 and p.y > r + 0.001:
			return np
		p = np
		v = res[1]
		s = res[2]
		t += dt
		if v.length() < 0.2:
			return p
	return p

## Time for a free ball to arrive within `radius` of a point (or -1).
static func time_to_reach_point(pos: Vector3, vel: Vector3, spin: Vector3, target: Vector3,
		radius: float, cfg: SimConfig, max_t: float = 4.0) -> float:
	var p := pos
	var v := vel
	var s := spin
	var dt := 1.0 / 120.0
	var t := 0.0
	while t < max_t:
		var res := BallPhysics.predict_step(p, v, s, dt, cfg)
		p = res[0]
		v = res[1]
		s = res[2]
		t += dt
		if Vector2(p.x - target.x, p.z - target.z).length() <= radius:
			return t
	return -1.0

## Spin vector giving sideways bend for a given curve amount (-1..1) on a strike.
static func curve_spin(vel: Vector3, curve: float, cfg: SimConfig) -> Vector3:
	if vel.length() < 1.0:
		return Vector3.ZERO
	return Vector3.UP * (curve * cfg.f("kick.curve_max_spin"))

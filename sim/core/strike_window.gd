class_name StrikeWindow
extends RefCounted

## L2 3.4 — the anti-pinball mechanism. A player may only strike the ball cleanly
## near a foot plant; off-phase contacts are scuffs, not misses.
##
## Stride phase is a pure function of the player's own accumulated stride, advanced
## in Locomotion, so it is deterministic and view-independent (INVARIANT 11).

const PLANT_A := 0.0    # two plants per stride cycle
const PLANT_B := 0.5

static func stride_period(p: PlayerState, cfg: SimConfig) -> float:
	var slow := cfg.stride_slow
	var fast := cfg.stride_fast
	var vmax := Locomotion.top_speed(p, cfg)
	var frac := clampf(p.speed() / maxf(vmax, 0.1), 0.0, 1.0)
	return lerpf(slow, fast, frac) / maxf(p.stride_adjust, 0.5)

static func phase_at(p: PlayerState) -> float:
	return p.stride_phase

## 0 = scuff, 1 = clean contact.
static func quality(p: PlayerState, cfg: SimConfig) -> float:
	var w := cfg.strike_window
	var d := minf(_dist_to_plant(p.stride_phase, PLANT_A), _dist_to_plant(p.stride_phase, PLANT_B))
	if d >= w:
		return cfg.scuff_quality
	var q := 1.0 - (d / w)
	# smoothstep so the window has soft edges rather than a cliff
	q = q * q * (3.0 - 2.0 * q)
	return lerpf(cfg.scuff_quality, 1.0, q)

## Ball height also matters: a ball at shin height is easier to strike than one
## at chest height (heading is a separate mechanic above 1.7 m).
static func quality_for_ball(p: PlayerState, b: BallState, cfg: SimConfig) -> float:
	var q := quality(p, cfg)
	var h := b.pos.y
	if h > 0.9:
		q *= clampf(1.0 - (h - 0.9) * 0.7, 0.25, 1.0)
	return q

## "Adjusting your feet": a player who has committed to striking may modulate
## stride rate slightly to arrive in phase. Deterministic, attribute-scaled.
## Solve for the stride rate that puts a plant on the ball at the moment of
## contact, within what a player can actually modulate. This is what "adjusting
## your feet" is: with time, a good player arrives in phase; with no time, they
## take it as it comes and scuff it.
static func adjust_towards_plant(p: PlayerState, time_to_ball: float, cfg: SimConfig) -> void:
	if time_to_ball <= 0.0 or time_to_ball > 1.6:
		p.stride_adjust = 1.0
		return
	var period := stride_period(p, cfg) * maxf(p.stride_adjust, 0.5)   # unadjusted base
	if period <= 0.0:
		return
	var skill := 0.5 + 0.5 * p.attr01(Attributes.A.COMPOSURE)
	var span: float = clampf(cfg.f("strike.adjust_gain") * 1.5 * skill, 0.0, 0.30)
	var k := time_to_ball / period
	if k <= 0.001:
		return
	var best := 1.0
	var best_err := 1e9
	for n in range(0, int(ceil(k)) + 2):
		for target in [PLANT_A, PLANT_B]:
			var a: float = (float(n) + float(target) - p.stride_phase) / k
			if a < 1.0 - span or a > 1.0 + span:
				continue
			var err := absf(a - 1.0)
			if err < best_err:
				best_err = err
				best = a
	p.stride_adjust = clampf(best, 1.0 - span, 1.0 + span)

static func _dist_to_plant(phase: float, plant: float) -> float:
	var d := absf(phase - plant)
	return minf(d, 1.0 - d)

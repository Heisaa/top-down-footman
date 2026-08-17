class_name Stats
extends RefCounted

## L3 1.7.6 — proportions get Wilson intervals, not normal approximations. The
## normal approximation is visibly wrong at the low rates that matter here
## (corner-to-goal at 3%, red cards at 1%).

const Z := 1.96

static func wilson(successes: int, n: int) -> Vector2:
	if n <= 0:
		return Vector2(0.0, 1.0)
	var p := float(successes) / float(n)
	var z2 := Z * Z
	var denom := 1.0 + z2 / float(n)
	var centre := (p + z2 / (2.0 * float(n))) / denom
	var margin := Z * sqrt(p * (1.0 - p) / float(n) + z2 / (4.0 * float(n) * float(n))) / denom
	return Vector2(maxf(0.0, centre - margin), minf(1.0, centre + margin))

static func wilson_half_width(p: float, n: int) -> float:
	if n <= 0:
		return 1.0
	var iv := wilson(int(round(p * float(n))), n)
	return (iv.y - iv.x) * 0.5

## Trials needed for a given half-width at a given rate — used when a band is
## declared too tight for its trial count.
static func trials_for(p: float, half_width: float) -> int:
	var n := 50
	while n < 200000:
		if wilson_half_width(p, n) <= half_width:
			return n
		n = int(float(n) * 1.3) + 10
	return n

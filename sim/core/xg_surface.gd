class_name XgSurface
extends RefCounted

## Coarse expected-goals surface over distance and angle. It is the single most
## load-bearing number in the stub layer (2.3), since it sets the goal total that
## everything else is later measured against, so it is anchored to published
## aggregates rather than invented:
##
##   open-play conversion, 2022 World Cup (StatsBomb open data, no penalties)
##     0-6 yd   50 shots   44%
##     6-12 yd  314 shots  19%
##     12-18 yd 366 shots  13%
##     18-24 yd 314 shots   5%
##     24-40 yd 381 shots   2%
##   mean shot value across the tournament: 0.107 xG
##
## The distance curve below reproduces that table to within a point or two.

const A := 0.68
const K := 0.135
const ANGLE_REF := 0.62      # radians; a central 12 m shot subtends roughly this

static func value(pos: Vector3, shooting_team: int) -> float:
	var defending := 1 - shooting_team
	var d := Pitch.dist_to_goal(pos, defending)
	var ang := Pitch.goal_angle(pos, defending)
	var base := A * exp(-K * d)
	var angle_factor := clampf(0.35 + 0.65 * (ang / ANGLE_REF), 0.15, 1.25)
	return clampf(base * angle_factor, 0.001, 0.95)

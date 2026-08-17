class_name Boundary
extends RefCounted

## L2 5.1. Runs at sub-step resolution against the swept segment, not per tick: at
## 30 m/s the ball travels 50 cm per base tick and can cross a line and return
## between two samples.
##
## Whole ball over the line means testing against the line inset by the ball
## radius. Goal detection is the same test against the goal-mouth volume.
##
## Returns {} for "still in play", otherwise a description of the crossing. It
## never writes the ball — the caller inside sim/mechanics/ball/ does that
## (INVARIANT 1).

static func test_segment(ctx: SimContext, p0: Vector3, p1: Vector3) -> Dictionary:
	var r: float = ctx.cfg.f("ball.radius")
	var s := ctx.world

	# A ball that is ALREADY outside — because it came to rest exactly on a line,
	# or because a contact nudged it over one — must still be given out. This is
	# the "ball at rest exactly on a line" deadlock from 2.7, and without this the
	# only thing that notices is the watchdog, five seconds later.
	if not _inside(p1, r):
		return _award(ctx, p1, r)

	# --- goal lines ---
	for team_defending in [0, 1]:
		var line := Pitch.goal_line_x(team_defending)
		var inset := line + (-r if team_defending == 0 else r)
		var crossed := false
		var t := 0.0
		if team_defending == 0 and p1.x <= inset and p0.x > inset:
			crossed = true
			t = _param(p0.x, p1.x, inset)
		elif team_defending == 1 and p1.x >= inset and p0.x < inset:
			crossed = true
			t = _param(p0.x, p1.x, inset)
		if not crossed:
			continue
		var at := p0.lerp(p1, t)
		var in_mouth := absf(at.z - Pitch.HALF_WIDTH) < Pitch.GOAL_HALF - r * 0.5 \
			and at.y < Pitch.GOAL_HEIGHT - r * 0.5
		if in_mouth:
			return {
				"goal": true,
				"pos": at,
				"scoring_team": 1 - team_defending,
				"conceding_team": team_defending,
			}
		# out of play over the goal line: corner or goal kick, by last toucher
		var last: int = s.ball.last_toucher
		var last_team: int = s.players[last].team if last >= 0 else 1 - team_defending
		var kind: int = RestartState.Kind.CORNER if last_team == team_defending else RestartState.Kind.GOAL_KICK
		var team: int = (1 - team_defending) if kind == RestartState.Kind.CORNER else team_defending
		return {
			"goal": false,
			"pos": at,
			"kind": kind,
			"team": team,
			"reason": "goal_line",
		}

	# --- touchlines ---
	var z_lo := -r
	var z_hi := Pitch.WIDTH + r
	if (p1.z <= z_lo and p0.z > z_lo) or (p1.z >= z_hi and p0.z < z_hi):
		var edge: float = z_lo if p1.z <= z_lo else z_hi
		var t2 := _param(p0.z, p1.z, edge)
		var at2 := p0.lerp(p1, t2)
		var last2: int = s.ball.last_toucher
		var last_team2: int = s.players[last2].team if last2 >= 0 else 0
		return {
			"goal": false,
			"pos": at2,
			"kind": RestartState.Kind.THROW_IN,
			"team": 1 - last_team2,
			"reason": "touchline",
		}
	return {}

static func _inside(p: Vector3, r: float) -> bool:
	return p.x > -r and p.x < Pitch.LENGTH + r and p.z > -r and p.z < Pitch.WIDTH + r

## Ball already out: work out which restart it is from where it sits.
static func _award(ctx: SimContext, at: Vector3, r: float) -> Dictionary:
	var s := ctx.world
	var last: int = s.ball.last_toucher
	var last_team: int = s.players[last].team if last >= 0 else 0
	if at.z <= -r or at.z >= Pitch.WIDTH + r:
		return {"goal": false, "pos": at, "kind": RestartState.Kind.THROW_IN,
			"team": 1 - last_team, "reason": "touchline"}
	var team_defending := 0 if at.x <= 0.0 else 1
	if absf(at.z - Pitch.HALF_WIDTH) < Pitch.GOAL_HALF - r * 0.5 and at.y < Pitch.GOAL_HEIGHT - r * 0.5:
		return {"goal": true, "pos": at, "scoring_team": 1 - team_defending,
			"conceding_team": team_defending}
	var kind: int = RestartState.Kind.CORNER if last_team == team_defending else RestartState.Kind.GOAL_KICK
	var team: int = (1 - team_defending) if kind == RestartState.Kind.CORNER else team_defending
	return {"goal": false, "pos": at, "kind": kind, "team": team, "reason": "goal_line"}

static func _param(a: float, b: float, x: float) -> float:
	if absf(b - a) < 1e-9:
		return 0.0
	return clampf((x - a) / (b - a), 0.0, 1.0)

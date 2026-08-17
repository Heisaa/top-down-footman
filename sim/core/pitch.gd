class_name Pitch
extends RefCounted

## Pitch geometry. Origin at a corner: x along the length, z across, y up.
## Team 0 defends x = 0 and attacks +x; team 1 defends x = LENGTH and attacks -x.

const LENGTH := 105.0
const WIDTH := 68.0
const HALF_LENGTH := 52.5
const HALF_WIDTH := 34.0
const CENTRE := Vector3(52.5, 0.0, 34.0)

const GOAL_WIDTH := 7.32
const GOAL_HALF := 3.66
const GOAL_HEIGHT := 2.44

const PENALTY_DEPTH := 16.5
const PENALTY_HALF_WIDTH := 20.16
const SIX_YARD_DEPTH := 5.5
const SIX_YARD_HALF_WIDTH := 9.16
const PENALTY_SPOT := 11.0
const CENTRE_CIRCLE_R := 9.15

const BALL_RADIUS := 0.11

static func goal_line_x(team: int) -> float:
	# The goal line this team defends.
	return 0.0 if team == 0 else LENGTH

static func attack_dir(team: int) -> float:
	return 1.0 if team == 0 else -1.0

static func goal_centre(team_defending: int) -> Vector3:
	return Vector3(goal_line_x(team_defending), GOAL_HEIGHT * 0.5, HALF_WIDTH)

static func goal_mouth_centre(team_defending: int) -> Vector3:
	return Vector3(goal_line_x(team_defending), 0.0, HALF_WIDTH)

static func in_penalty_area(team_defending: int, p: Vector3) -> bool:
	if absf(p.z - HALF_WIDTH) > PENALTY_HALF_WIDTH:
		return false
	if team_defending == 0:
		return p.x >= -0.001 and p.x <= PENALTY_DEPTH
	return p.x <= LENGTH + 0.001 and p.x >= LENGTH - PENALTY_DEPTH

static func in_six_yard(team_defending: int, p: Vector3) -> bool:
	if absf(p.z - HALF_WIDTH) > SIX_YARD_HALF_WIDTH:
		return false
	if team_defending == 0:
		return p.x >= 0.0 and p.x <= SIX_YARD_DEPTH
	return p.x <= LENGTH and p.x >= LENGTH - SIX_YARD_DEPTH

static func penalty_spot(team_defending: int) -> Vector3:
	var x := PENALTY_SPOT if team_defending == 0 else LENGTH - PENALTY_SPOT
	return Vector3(x, 0.0, HALF_WIDTH)

static func inside_pitch(p: Vector3) -> bool:
	return p.x >= 0.0 and p.x <= LENGTH and p.z >= 0.0 and p.z <= WIDTH

static func clamp_to_pitch(p: Vector3, margin: float = 0.0) -> Vector3:
	return Vector3(
		clampf(p.x, margin, LENGTH - margin),
		p.y,
		clampf(p.z, margin, WIDTH - margin))

## Angle (radians) subtended by the goal from a point — used by shot models and xG.
static func goal_angle(from: Vector3, team_defending: int) -> float:
	var gx := goal_line_x(team_defending)
	var a := Vector2(gx - from.x, HALF_WIDTH - GOAL_HALF - from.z)
	var b := Vector2(gx - from.x, HALF_WIDTH + GOAL_HALF - from.z)
	var la := a.length()
	var lb := b.length()
	if la < 0.001 or lb < 0.001:
		return 0.0
	var c := clampf(a.dot(b) / (la * lb), -1.0, 1.0)
	return acos(c)

static func dist_to_goal(from: Vector3, team_defending: int) -> float:
	var g := goal_mouth_centre(team_defending)
	return Vector2(g.x - from.x, g.z - from.z).length()

class_name Value
extends RefCounted

## L3 6.4 — the xT value grid the agent scores options against.
##
## 16 x 10 cells over 105 x 68 m, stored in ATTACK-NORMALISED coordinates so one
## table serves both teams: cx counts up the pitch towards the goal a team is
## attacking, cz across it. Reading the same point in the opponent's direction is
## therefore a coordinate flip, not a second table — which is what makes
## `xt_opp()` cheap, and what makes a centre-back conservative with no
## "be conservative" rule anywhere (6.4.1).
##
## A cell value is P(this possession ends in a goal for the team holding the
## ball). tools/fit_xt.gd measures exactly that from a batch run's event logs.
##
## INVARIANT 9: the grid is genuinely circular — the agent's decisions change the
## possessions the next fit is measured from — so it is handled as a bounded outer
## loop. One table is named in the config (`ai.xt_table`), recorded in every run
## manifest, FROZEN for the duration of an item's work, and refitted only at item
## boundaries. Nothing in sim/ may refit or swap it mid-run.
##
## Lookups are per cell, not interpolated. 6.4.2 sizes the grid for RANKING
## options, not for resolving two adjacent cells, and the fit's 3x3 smoothing is
## what keeps neighbouring cells from disagreeing sharply.

const TABLE_DIR := "res://sim/ai/tables"
const NX := 16
const NZ := 10
const CELL_COUNT := NX * NZ

## Name -> cells. The CACHE is static and that is safe, because a loaded grid is
## immutable; the ACTIVE grid is not static, it hangs off SimContext. Divergence
## runs two contexts side by side in one process specifically to compare two
## configs, and comparing two value grids is a thing someone will want to do —
## a static "current grid" would quietly give both worlds the same one.
static var _tables: Dictionary = {}

## Loaded once per run by SimContext.make, from the name the config carries.
static func load_cells(name: String) -> PackedFloat32Array:
	return _load(name)

static func ready(cells: PackedFloat32Array) -> bool:
	return cells.size() == CELL_COUNT

## Cell index of a point, in the attacking team's own frame.
static func cell_of(pos: Vector3, attacking_team: int) -> int:
	var x := pos.x if attacking_team == 0 else Pitch.LENGTH - pos.x
	# a 180-degree rotation, not a mirror: flipping x alone would swap the pitch's
	# handedness, so a left winger would read as a right winger. The fitted grid is
	# symmetric in z anyway, but the frame should still be the true one.
	var z := pos.z if attacking_team == 0 else Pitch.WIDTH - pos.z
	var cx := clampi(int(x / (Pitch.LENGTH / float(NX))), 0, NX - 1)
	var cz := clampi(int(z / (Pitch.WIDTH / float(NZ))), 0, NZ - 1)
	return cx * NZ + cz

## Value of holding the ball at `pos` to the team attacking in `attacking_team`'s
## direction. Zero when no grid is loaded, so a missing table makes every option
## score the same rather than silently preferring one.
static func xt(ctx: SimContext, pos: Vector3, attacking_team: int) -> float:
	if ctx.xt_cells.size() != CELL_COUNT:
		return 0.0
	return ctx.xt_cells[cell_of(pos, attacking_team)]

## The same point read in the opponent's attacking direction: what a turnover
## here would hand them.
static func xt_opp(ctx: SimContext, pos: Vector3, attacking_team: int) -> float:
	return xt(ctx, pos, 1 - attacking_team)

## 6.4.1. `p` is the agent's belief that the option arrives; `target` where the
## ball ends up if it does; `here` where it is now, which HOLD is scored against.
##
## The turnover term is read in the opponent's direction at the TARGET, because
## that is where the ball is when it is lost.
static func score_option(ctx: SimContext, p: float, target: Vector3,
		attacking_team: int, lambda_turnover_: float) -> float:
	var pc := clampf(p, 0.0, 1.0)
	return pc * xt(ctx, target, attacking_team) \
		- (1.0 - pc) * lambda_turnover_ * xt_opp(ctx, target, attacking_team)

## Risk appetite. `momentum_mult` is 1.0 until item 9 lands MOMENTUM; the hook
## exists now so 9.7 does not have to reach into item 6 later (the 7.9 contract,
## applied in reverse).
static func lambda_turnover(aggression01: float, momentum_mult: float = 1.0) -> float:
	return (1.30 - 0.60 * clampf(aggression01, 0.0, 1.0)) * momentum_mult

## Test hook: forget what is loaded, so a regenerated grid is picked up without
## restarting the process.
static func reset() -> void:
	_tables.clear()

static func _load(name: String) -> PackedFloat32Array:
	if _tables.has(name):
		return _tables[name]
	var out := PackedFloat32Array()
	var path := "%s/%s.json" % [TABLE_DIR, name]
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		push_error("value grid missing: %s — run tools/fit_xt.gd, or set ai.xt_table=xt_seed" % path)
		_tables[name] = out
		return out
	var v: Variant = JSON.parse_string(txt)
	if typeof(v) != TYPE_DICTIONARY:
		push_error("value grid is not a JSON object: %s" % path)
		_tables[name] = out
		return out
	var t: Dictionary = v
	var dims: Array = t.get("dims", [])
	if dims.size() != 2 or int(dims[0]) != NX or int(dims[1]) != NZ:
		push_error("value grid %s is %s, this build reads %dx%d" % [path, str(dims), NX, NZ])
		_tables[name] = out
		return out
	var raw: Array = t.get("cells", [])
	if raw.size() != CELL_COUNT:
		push_error("value grid %s has %d cells, expected %d" % [path, raw.size(), CELL_COUNT])
		_tables[name] = out
		return out
	for x in raw:
		out.append(float(x))
	_tables[name] = out
	return out

class_name Belief
extends RefCounted

## L3 6.2 — the agent's internal models, fitted from the sim's own output.
##
## The agent has to answer "will this pass arrive?" and "is this shot worth
## taking?" in microseconds; the physics layer answers the same questions in
## milliseconds. These tables are the physics layer's answers, measured by
## tools/fit_beliefs.gd over the fit_only sweep scenarios and interpolated here.
##
## Two things worth stating plainly:
##
## 1. `shot_value` is NOT `XgSurface`. XgSurface is a geometric prior over shot
##    positions; this is what the kick model plus the goalkeeper actually deliver,
##    which is a measurably different number.
## 2. The table is the truth and the agent gets a corrupted read (6.2.4): scoring
##    code adds noise scaled by `decisions` / `composure` so weak players misjudge
##    in a football-shaped way rather than rolling dice.
##
## INVARIANT 9: fitted only from `belief_source` scenarios, which may pin nothing
## above layer 4. That is what makes the fit one-directional and terminating.

const TABLE_DIR := "res://sim/ai/tables"

static var _tables: Dictionary = {}
static var _missing: Dictionary = {}

## P(a pass over `dist` metres at `angle` degrees off the passer's facing, to a
## receiver under `pressure`, played by a passer of `skill` (0..100), arrives).
static func pass_success(dist: float, angle: float, pressure: float, skill: float) -> float:
	return _lookup("pass_success", PackedFloat32Array([dist, absf(angle), pressure, skill]))

## P(a shot from `dist` metres at `angle` degrees off the goal's centre line,
## under `pressure`, struck by a player of `finishing` (0..100), is a goal).
static func shot_value(dist: float, angle: float, pressure: float, finishing: float) -> float:
	return _lookup("shot_value", PackedFloat32Array([dist, absf(angle), pressure, finishing]))

## Estimate noise (6.2.4). Drawn by the caller from Stream.DECISION — this only
## says how wide the draw is.
static func sigma_pass(decisions01: float, pressure: float) -> float:
	return 0.16 * (1.0 - clampf(decisions01, 0.0, 1.0)) * (1.0 + 0.5 * clampf(pressure, 0.0, 1.0))

static func sigma_shot(composure01: float, pressure: float) -> float:
	return 0.14 * (1.0 - clampf(composure01, 0.0, 1.0)) * (1.0 + 0.5 * clampf(pressure, 0.0, 1.0))

static func ready(name: String) -> bool:
	return not _load(name).is_empty()

## Generic read, for tools and for tables item 6 adds later. The two named
## helpers above are what scoring code should call.
static func lookup(name: String, q: PackedFloat32Array) -> float:
	return _lookup(name, q)

## Multilinear interpolation, clamped at the ends. No extrapolation: a 60 m pass
## reads the 45 m value, which is wrong in the conservative direction.
static func _lookup(name: String, q: PackedFloat32Array) -> float:
	var t := _load(name)
	if t.is_empty():
		return 0.0
	var coords: Array = t["_coords"]
	var dims: PackedInt32Array = t["_dims"]
	var n := dims.size()
	var lo := PackedInt32Array()
	var frac := PackedFloat32Array()
	lo.resize(n)
	frac.resize(n)
	for i in range(n):
		var axis: PackedFloat32Array = coords[i]
		var br := _bracket(axis, q[i] if i < q.size() else 0.0)
		lo[i] = int(br.x)
		frac[i] = br.y
	var cells: PackedFloat32Array = t["_cells"]
	var acc := 0.0
	for corner in range(1 << n):
		var w := 1.0
		var flat := 0
		for i in range(n):
			var bit := (corner >> i) & 1
			var ii := mini(lo[i] + bit, dims[i] - 1)
			w *= frac[i] if bit == 1 else 1.0 - frac[i]
			flat = flat * dims[i] + ii
		if w > 0.0:
			acc += w * cells[flat]
	return clampf(acc, 0.0, 1.0)

## Returns (lower index, fraction). Handles a descending axis, because the
## pressure axis is stored against measured pressure and pressure falls as the
## marker distance the sweep set rises.
static func _bracket(coords: PackedFloat32Array, x: float) -> Vector2:
	var n := coords.size()
	if n <= 1:
		return Vector2(0.0, 0.0)
	var ascending := coords[n - 1] >= coords[0]
	var s := 1.0 if ascending else -1.0
	var v := s * x
	if v <= s * coords[0]:
		return Vector2(0.0, 0.0)
	if v >= s * coords[n - 1]:
		return Vector2(float(n - 2), 1.0)
	for i in range(n - 1):
		var a := s * coords[i]
		var b := s * coords[i + 1]
		if v >= a and v <= b:
			var span := b - a
			return Vector2(float(i), 0.0 if absf(span) < 1e-6 else (v - a) / span)
	return Vector2(float(n - 2), 1.0)

## An empty dictionary means "no table" — every caller checks, and returning a
## typed value keeps this file compiling under the project's strict warnings.
static func _load(name: String) -> Dictionary:
	if _tables.has(name):
		return _tables[name]
	var path := "%s/%s.json" % [TABLE_DIR, name]
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		if not _missing.has(name):
			_missing[name] = true
			push_error("belief table missing: %s — run tools/fit_beliefs.gd" % path)
		return {}
	var v: Variant = JSON.parse_string(txt)
	if typeof(v) != TYPE_DICTIONARY:
		push_error("belief table is not a JSON object: %s" % path)
		return {}
	var t: Dictionary = v
	var coords: Array = []
	var dims := PackedInt32Array()
	for a in t["axes"]:
		var ad: Dictionary = a
		var src: Array = ad["measured"] if String(ad.get("lookup", "")) == "measured" else ad["values"]
		var c := PackedFloat32Array()
		for x in src:
			c.append(float(x))
		coords.append(c)
		dims.append(c.size())
	var cells := PackedFloat32Array()
	for x2 in t["cells"]:
		cells.append(float(x2))
	t["_coords"] = coords
	t["_dims"] = dims
	t["_cells"] = cells
	_tables[name] = t
	return t

## Test hook: forget what is loaded, so a regenerated table is picked up without
## restarting the process.
static func reset() -> void:
	_tables.clear()
	_missing.clear()

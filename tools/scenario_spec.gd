class_name ScenarioSpec
extends RefCounted

## L3 1.7.1 — declarative JSON, one file per scenario, no code. Anything needing
## code is a missing predicate in the standard library (1.7.4), not a reason to
## make scenarios scriptable.
##
## validate() fails loudly at LOAD, not mid-run: unknown attribute names, bands on
## undeclared outcomes, unknown mechanic ids, pinnings that violate the mechanic
## dependency DAG, a missing TICK_LIMIT, belief_source on a scenario pinning a
## layer-5+ mechanic real, and bands too narrow for the trial count.
##
## L3 6.2.2 adds `sweep`: one spec expands into a grid of cells, each cell a
## derived spec measuring a neighbourhood of the parameter space. This is how the
## belief tables are fitted, and it answers the 1.7 open question in favour of a
## field on the existing spec rather than a second scenario type.

class Placement extends RefCounted:
	var role: String = ""
	var team: int = 0
	var pos: Vector3 = Vector3.ZERO
	var jitter: Vector3 = Vector3.ZERO
	var facing_deg: float = 0.0
	var facing_jitter_deg: float = 0.0
	var velocity: Vector3 = Vector3.ZERO
	var attributes: Dictionary = {}
	var gk: bool = false
	var intent: String = ""

## One swept parameter. `kind` says what the value means; `values` are the cell
## centres, and a cell measures the neighbourhood around one because placement
## jitter still applies inside it (1.7.3).
class SweepAxis extends RefCounted:
	var id: String = ""
	var kind: String = ""          # range_to | bearing_to | marker_at | attribute
	var role: String = ""          # placement this axis moves or modifies
	var attr: String = ""          # attribute kind only
	var origin: String = "actor"   # range_to/bearing_to measure from: actor | goal
	var toward: String = "actor"   # marker_at places the marker toward: actor | goal
	var values: PackedFloat32Array = PackedFloat32Array()

class Sweep extends RefCounted:
	var trials_per_cell: int = 150
	var actor: String = ""         # the placement doing the acting; default: the first
	var axes: Array = []

	func cell_count() -> int:
		var n := 1
		for a in axes:
			n *= maxi((a as SweepAxis).values.size(), 1)
		return n

	## Row-major: the last axis varies fastest, so neighbouring cell indices are
	## neighbours in the table too.
	func coords_of(index: int) -> PackedInt32Array:
		var out := PackedInt32Array()
		out.resize(axes.size())
		var rem := index
		for i in range(axes.size() - 1, -1, -1):
			var n: int = maxi((axes[i] as SweepAxis).values.size(), 1)
			out[i] = rem % n
			rem /= n
		return out

	func key_of(coords: PackedInt32Array) -> String:
		var parts := PackedStringArray()
		for i in range(axes.size()):
			var a: SweepAxis = axes[i]
			parts.append("%s%s" % [a.id.substr(0, 1), String.num(a.values[coords[i]], 2)])
		return "_".join(parts)

var id: String = ""
var owner_layer: int = 0
var trials: int = 500
var pinning: MechanicPinning = MechanicPinning.all_stub()
var belief_source: bool = false
var fit_only: bool = false         # exists to produce fitting data, not to assert a band
var sweep: Sweep = null
var fit: Dictionary = {}           # {table, success, pressure_axis, pressure_field}
var ball_pos: Vector3 = Pitch.CENTRE
var ball_jitter: Vector3 = Vector3.ZERO
var ball_velocity: Vector3 = Vector3.ZERO
var placements: Array = []
var terminate: Array = []          # [{"kind": Term, "arg": Variant}]
var outcomes: PackedStringArray = PackedStringArray()
var bands: Dictionary = {}         # outcome -> Vector2
var tunables: Dictionary = {}      # per-scenario config overrides
var warnings: Array[String] = []
var source_path: String = ""

static func load_file(path: String) -> ScenarioSpec:
	var spec := ScenarioSpec.new()
	spec.source_path = path
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		push_error("scenario not found: %s" % path)
		return spec
	var v: Variant = JSON.parse_string(txt)
	if typeof(v) != TYPE_DICTIONARY:
		push_error("scenario is not a JSON object: %s" % path)
		return spec
	var d: Dictionary = v
	spec.id = String(d.get("id", path.get_file().get_basename()))
	spec.owner_layer = int(d.get("owner_layer", 0))
	spec.trials = int(d.get("trials", 500))
	spec.belief_source = bool(d.get("belief_source", false))
	spec.fit_only = bool(d.get("fit_only", false))
	spec.fit = d.get("fit", {})
	if d.has("sweep"):
		spec.sweep = _parse_sweep(d["sweep"])
	if d.has("mechanics"):
		spec.pinning = MechanicPinning.from_dict(d["mechanics"])
	var ball: Dictionary = d.get("ball", {})
	spec.ball_pos = _vec(ball.get("pos", [52.5, 0.11, 34.0]))
	spec.ball_jitter = _vec(ball.get("jitter", [0, 0, 0]))
	spec.ball_velocity = _vec(ball.get("velocity", [0, 0, 0]))
	for pd in d.get("placements", []):
		var p := Placement.new()
		p.role = String(pd.get("role", ""))
		p.team = int(pd.get("team", 0))
		p.pos = _vec(pd.get("pos", [52.5, 0, 34]))
		p.jitter = _vec(pd.get("jitter", [0, 0, 0]))
		p.facing_deg = float(pd.get("facing_deg", 0.0))
		p.facing_jitter_deg = float(pd.get("facing_jitter_deg", 0.0))
		p.velocity = _vec(pd.get("velocity", [0, 0, 0]))
		p.attributes = pd.get("attributes", {})
		p.gk = bool(pd.get("gk", false))
		p.intent = String(pd.get("intent", ""))
		spec.placements.append(p)
	for t in d.get("terminate", []):
		if typeof(t) == TYPE_STRING:
			spec.terminate.append({"kind": Termination.id_of(String(t)), "arg": null, "name": String(t)})
		elif typeof(t) == TYPE_DICTIONARY:
			for k in (t as Dictionary).keys():
				spec.terminate.append({"kind": Termination.id_of(String(k)), "arg": t[k], "name": String(k)})
	spec.outcomes = PackedStringArray(d.get("outcomes", []))
	spec.tunables = d.get("tunables", {})
	for k in d.get("bands", {}).keys():
		var b: Array = d["bands"][k]
		spec.bands[String(k)] = Vector2(float(b[0]), float(b[1]))
	return spec

const AXIS_KINDS := ["range_to", "bearing_to", "marker_at", "attribute"]
## A marker distance at or beyond this means "no marker in this cell" — the
## unpressured corner of the grid, expressed in the same units as the rest of the
## axis so it interpolates rather than needing a special case.
const MARKER_ABSENT := 90.0
## A typo in a sweep should not be able to launch a three-hour run.
const MAX_SWEEP_TRIALS := 200000

func placement_named(role: String) -> Placement:
	for p in placements:
		if (p as Placement).role == role:
			return p
	return null

## The placement doing the acting: the passer, the shooter. Everything a sweep
## measures is relative to it.
func actor_placement() -> Placement:
	if sweep != null and not sweep.actor.is_empty():
		var named := placement_named(sweep.actor)
		if named != null:
			return named
	return placements[0] if not placements.is_empty() else null

func duplicate_spec() -> ScenarioSpec:
	var c := ScenarioSpec.new()
	c.id = id
	c.owner_layer = owner_layer
	c.trials = trials
	c.pinning = pinning
	c.belief_source = belief_source
	c.fit_only = fit_only
	c.ball_pos = ball_pos
	c.ball_jitter = ball_jitter
	c.ball_velocity = ball_velocity
	c.terminate = terminate.duplicate()
	c.outcomes = outcomes.duplicate()
	c.bands = bands.duplicate()
	c.tunables = tunables.duplicate()
	c.source_path = source_path
	for pl in placements:
		var o: Placement = pl
		var n := Placement.new()
		n.role = o.role
		n.team = o.team
		n.pos = o.pos
		n.jitter = o.jitter
		n.facing_deg = o.facing_deg
		n.facing_jitter_deg = o.facing_jitter_deg
		n.velocity = o.velocity
		n.attributes = o.attributes.duplicate()
		n.gk = o.gk
		n.intent = o.intent
		c.placements.append(n)
	return c

## One cell of the sweep as an ordinary spec — so the trial runner, the
## classifier and the band machinery need to know nothing about sweeps.
func derive_cell(coords: PackedInt32Array) -> ScenarioSpec:
	var c := duplicate_spec()
	if sweep == null:
		return c
	c.id = "%s#%s" % [id, sweep.key_of(coords)]
	c.trials = sweep.trials_per_cell
	var actor := c.actor_placement()
	if actor == null:
		return c

	# Gather first, apply second: distance and bearing are two axes describing one
	# position, and applying them as they are read would place the role twice.
	var geo := {}
	var geo_order: Array = []      # never iterate a Dictionary where order matters
	var markers: Array = []
	for i in range(sweep.axes.size()):
		var a: SweepAxis = sweep.axes[i]
		if a.values.is_empty():
			continue
		var v := a.values[coords[i]]
		match a.kind:
			"range_to", "bearing_to":
				if not geo.has(a.role):
					geo[a.role] = {"origin": a.origin}
					geo_order.append(a.role)
				if a.kind == "range_to":
					geo[a.role]["dist"] = v
				else:
					geo[a.role]["bearing"] = v
			"marker_at":
				markers.append({"role": a.role, "toward": a.toward, "dist": v})
			"attribute":
				var target := c.placement_named(a.role) if not a.role.is_empty() else actor
				if target != null:
					target.attributes[a.attr] = v

	for role in geo_order:
		var pl := c.placement_named(String(role))
		if pl == null:
			continue
		var g: Dictionary = geo[role]
		var from_goal := String(g.get("origin", "actor")) == "goal"
		var origin: Vector3 = Pitch.goal_mouth_centre(1 - actor.team) if from_goal else actor.pos
		# Base direction, which bearings are measured from: out of the attacked goal
		# back into the pitch, or the actor's own facing.
		var base_ang := deg_to_rad(actor.facing_deg)
		if from_goal:
			base_ang = PI if Pitch.attack_dir(actor.team) > 0.0 else 0.0
		var rel := Vector3(pl.pos.x - origin.x, 0.0, pl.pos.z - origin.z)
		var cur_dist := rel.length()
		var cur_bearing := 0.0
		if cur_dist > 0.01:
			cur_bearing = rad_to_deg(atan2(rel.z, rel.x) - base_ang)
		var dist := float(g.get("dist", cur_dist))
		var bearing := float(g.get("bearing", cur_bearing))
		var ang := base_ang + deg_to_rad(bearing)
		var want := Vector3(origin.x + cos(ang) * dist, 0.0, origin.z + sin(ang) * dist)
		want = Pitch.clamp_to_pitch(want, 1.0)
		var delta := want - pl.pos
		pl.pos = want
		# Face what the cell is about: the goal if the position is measured from
		# it, otherwise the player this one is receiving from.
		var look: Vector3 = origin if from_goal else actor.pos
		pl.facing_deg = rad_to_deg(atan2(look.z - want.z, look.x - want.x))
		# The ball sits at the actor's feet; if the actor moved, it moves with them.
		if pl == actor:
			c.ball_pos += delta

	for m in markers:
		var target := c.placement_named(String(m["role"]))
		var d := float(m["dist"])
		if target == null or d >= MARKER_ABSENT:
			continue
		var toward: Vector3 = actor.pos if String(m["toward"]) == "actor" \
			else Pitch.goal_mouth_centre(1 - actor.team)
		var dir := Vector3(toward.x - target.pos.x, 0.0, toward.z - target.pos.z)
		if dir.length() < 0.01:
			dir = Vector3(1.0, 0.0, 0.0)
		dir = dir.normalized()
		var mk := Placement.new()
		mk.role = "marker_%s" % target.role
		mk.team = 1 - actor.team
		mk.pos = Pitch.clamp_to_pitch(target.pos + dir * d, 1.0)
		mk.jitter = Vector3(0.4, 0.0, 0.4)
		mk.facing_deg = rad_to_deg(atan2(target.pos.z - mk.pos.z, target.pos.x - mk.pos.x))
		c.placements.append(mk)
	return c

func validate() -> Array[String]:
	var errs: Array[String] = []
	if id.is_empty():
		errs.append("scenario has no id")
	if owner_layer <= 0:
		errs.append("%s: owner_layer must be set — otherwise it is an integration test wearing a scenario's clothes" % id)
	for e in pinning.validate():
		errs.append("%s: %s" % [id, e])
	# core mechanics are real in every scenario: nothing measures anything without them
	for core in [Mechanics.M.BALL_PHYSICS, Mechanics.M.LOCOMOTION]:
		if not pinning.is_real(core):
			errs.append("%s: %s must be real in every scenario (L3 1.7.8)" % [id, Mechanics.name_of(core)])
	var has_limit := false
	for t in terminate:
		if int(t["kind"]) < 0:
			errs.append("%s: unknown termination predicate '%s'" % [id, t.get("name", "?")])
		if int(t["kind"]) == Termination.Term.TICK_LIMIT:
			has_limit = true
	if not has_limit:
		errs.append("%s: every scenario must declare TICK_LIMIT — a trial that cannot terminate is a hang, not a slow run" % id)
	for p in placements:
		for a in (p as Placement).attributes.keys():
			if Attributes.id_of(String(a)) < 0:
				errs.append("%s: unknown attribute '%s'" % [id, a])
	for b in bands.keys():
		if not outcomes.has(String(b)):
			errs.append("%s: band on undeclared outcome '%s'" % [id, b])
	if belief_source and pinning.highest_real_layer() >= 5:
		errs.append("%s: belief_source scenarios may not pin a layer-5+ mechanic real (INVARIANT 9)" % id)
	for t in tunables.keys():
		if not SimConfig.DEFAULTS.has(String(t)):
			errs.append("%s: unknown tunable override '%s'" % [id, t])
	errs.append_array(_validate_sweep())
	# power: warn at AUTHORING time when trials are too low for the declared band.
	# The run itself reports UNDERPOWERED rather than PASS (1.7.6), so this is a
	# warning, not a hard error.
	warnings.clear()
	for b in bands.keys():
		var band: Vector2 = bands[b]
		var p_mid := clampf((band.x + band.y) * 0.5, 0.001, 0.999)
		var half := Stats.wilson_half_width(p_mid, trials)
		if half > (band.y - band.x) * 0.75:
			warnings.append("%s: band %s [%.3f,%.3f] needs ~%d trials, has %d (95%% half-width %.3f)" %
				[id, b, band.x, band.y, Stats.trials_for(p_mid, (band.y - band.x) * 0.35), trials, half])
	return errs

## L3 6.2.2. A sweep that is wrong should fail here, not 200,000 trials later.
func _validate_sweep() -> Array[String]:
	var errs: Array[String] = []
	if sweep == null:
		return errs
	if not belief_source:
		errs.append("%s: sweep is only for belief_source scenarios (INVARIANT 9)" % id)
	if sweep.axes.is_empty():
		errs.append("%s: sweep declares no axes" % id)
	var seen := {}
	for ax in sweep.axes:
		var a: SweepAxis = ax
		if a.id.is_empty() or seen.has(a.id):
			errs.append("%s: sweep axis ids must be present and unique ('%s')" % [id, a.id])
		seen[a.id] = true
		if not AXIS_KINDS.has(a.kind):
			errs.append("%s: unknown sweep axis kind '%s'" % [id, a.kind])
		if a.values.is_empty():
			errs.append("%s: sweep axis '%s' has no values" % [id, a.id])
		for i in range(1, a.values.size()):
			if a.values[i] <= a.values[i - 1]:
				errs.append("%s: sweep axis '%s' values must ascend — they are interpolation coordinates" % [id, a.id])
				break
		if a.kind == "attribute" and Attributes.id_of(a.attr) < 0:
			errs.append("%s: sweep axis '%s' names unknown attribute '%s'" % [id, a.id, a.attr])
		if not a.role.is_empty() and placement_named(a.role) == null:
			errs.append("%s: sweep axis '%s' names unplaced role '%s'" % [id, a.id, a.role])
		if a.kind in ["range_to", "bearing_to"] and a.origin == "actor" \
				and placement_named(a.role) == actor_placement():
			errs.append("%s: sweep axis '%s' measures the actor from itself" % [id, a.id])
	if not sweep.actor.is_empty() and placement_named(sweep.actor) == null:
		errs.append("%s: sweep actor '%s' is not a placement" % [id, sweep.actor])
	if not fit.is_empty():
		for req in ["table", "success"]:
			if not fit.has(req):
				errs.append("%s: fit block needs '%s'" % [id, req])
		if fit.has("success") and not outcomes.has(String(fit["success"])):
			errs.append("%s: fit success outcome '%s' is not declared" % [id, fit["success"]])
	elif fit_only:
		errs.append("%s: fit_only scenario has no fit block — nothing would consume it" % id)
	var total := sweep.cell_count() * sweep.trials_per_cell
	if total > MAX_SWEEP_TRIALS:
		errs.append("%s: sweep is %d cells x %d trials = %d, over the %d ceiling" % [
			id, sweep.cell_count(), sweep.trials_per_cell, total, MAX_SWEEP_TRIALS])
	return errs

static func _parse_sweep(v: Variant) -> Sweep:
	if typeof(v) != TYPE_DICTIONARY:
		return null
	var d: Dictionary = v
	var sw := Sweep.new()
	sw.trials_per_cell = int(d.get("trials_per_cell", 150))
	sw.actor = String(d.get("actor", ""))
	for ad in d.get("axes", []):
		var a := SweepAxis.new()
		a.id = String(ad.get("id", ""))
		a.kind = String(ad.get("kind", ""))
		a.role = String(ad.get("role", ""))
		a.attr = String(ad.get("attr", ""))
		a.origin = String(ad.get("from", "actor"))
		a.toward = String(ad.get("toward", "actor"))
		var vals := PackedFloat32Array()
		for x in ad.get("values", []):
			vals.append(float(x))
		a.values = vals
		sw.axes.append(a)
	return sw

static func _vec(v: Variant) -> Vector3:
	if typeof(v) == TYPE_ARRAY and (v as Array).size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	return Vector3.ZERO

static func load_all(dir_path: String = "scenarios") -> Array:
	var out: Array = []
	var d := DirAccess.open(ProjectSettings.globalize_path("res://" + dir_path))
	if d == null:
		return out
	var files := d.get_files()
	files.sort()
	for f in files:
		if f.ends_with(".json"):
			out.append(ScenarioSpec.load_file("res://%s/%s" % [dir_path, f]))
	return out

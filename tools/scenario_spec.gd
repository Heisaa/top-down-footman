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

var id: String = ""
var owner_layer: int = 0
var trials: int = 500
var pinning: MechanicPinning = MechanicPinning.all_stub()
var belief_source: bool = false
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

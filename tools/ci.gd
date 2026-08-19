extends SceneTree

## Everything that runs on every commit.
##
##   godot --headless --script tools/ci.gd -- [--quick]
##
## 1. determinism lint (INVARIANT 2/3): no global RNG, no wall clock, no ball
##    position written outside sim/mechanics/ball/
## 2. attribute registry (INVARIANT 12), both directions
## 3. mechanic registry: every mechanic has the files it claims
## 4. scenario specs validate
## 5. a full ALL-STUB match, every commit, for the life of the project (2.10 4b) —
##    an unexercised stub rots, and then layer isolation quietly stops working
## 6. replay determinism: same seed twice, byte-identical (2.10 6)
## 7. the perf number, so a regression is attributable to a commit (1.10)
## 8. belief tables: present, shaped like the sweep that produced them, and fitted
##    from the physics layer as it stands today (L3 6.2.3)
## 9. the value grid the match config names: present, the shape this build reads,
##    and fitted from a run the current config would reproduce (L3 6.4.3)

var failures: Array[String] = []
var warnings: Array[String] = []

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	var quick := Cli.b(args, "quick")
	_lint_determinism()
	_check_attributes()
	_check_mechanics()
	_check_scenarios()
	_check_belief_tables()
	_check_value_grid()
	if not quick:
		_all_stub_match()
		_replay_determinism()
		_perf()
	print("")
	for w in warnings:
		print("WARN  %s" % w)
	for f in failures:
		print("FAIL  %s" % f)
	if failures.is_empty():
		print("CI OK (%d warnings)" % warnings.size())
	quit(1 if not failures.is_empty() else 0)

# --- 8. belief tables --------------------------------------------------------

## Staleness is a WARNING, not a failure: regeneration is ~15 minutes, and a
## commit hook that costs a quarter of an hour is a commit hook people bypass
## with --no-verify. The gate batch escalates the same check to a failure, which
## is the point at which a table fitted against a superseded physics layer would
## actually mislead someone (L3 6.2.3).
func _check_belief_tables() -> void:
	for spec in ScenarioSpec.load_all():
		if not spec.fit_only or spec.sweep == null:
			continue
		var name := String(spec.fit.get("table", ""))
		if name.is_empty():
			continue
		var path := "%s/%s.json" % [BeliefSources.TABLE_DIR, name]
		var txt := FileAccess.get_file_as_string(path)
		if txt.is_empty():
			warnings.append("belief table %s not fitted yet (tools/fit_beliefs.gd --spec %s)" % [name, spec.id])
			continue
		var v: Variant = JSON.parse_string(txt)
		if typeof(v) != TYPE_DICTIONARY:
			failures.append("belief table %s is not a JSON object" % path)
			continue
		var t: Dictionary = v
		# Shape first: a table whose axes no longer match the sweep that produced
		# it interpolates confidently against the wrong coordinates.
		var axes: Array = t.get("axes", [])
		if axes.size() != spec.sweep.axes.size():
			failures.append("belief table %s has %d axes, %s declares %d" % [
				name, axes.size(), spec.id, spec.sweep.axes.size()])
			continue
		var cells_expected := 1
		var shape_ok := true
		for i in range(axes.size()):
			var a: ScenarioSpec.SweepAxis = spec.sweep.axes[i]
			var ta: Dictionary = axes[i]
			if String(ta.get("id", "")) != a.id or (ta.get("values", []) as Array).size() != a.values.size():
				failures.append("belief table %s axis %d is '%s'[%d], %s declares '%s'[%d]" % [
					name, i, ta.get("id", ""), (ta.get("values", []) as Array).size(),
					spec.id, a.id, a.values.size()])
				shape_ok = false
				break
			cells_expected *= a.values.size()
		if not shape_ok:
			continue
		if (t.get("cells", []) as Array).size() != cells_expected:
			failures.append("belief table %s has %d cells, its axes describe %d" % [
				name, (t.get("cells", []) as Array).size(), cells_expected])
			continue
		if String(t.get("source_fingerprint", "")) != BeliefSources.fingerprint(spec.source_path):
			warnings.append("belief table %s is stale — the physics it was fitted from has moved (L3 6.2.3)" % name)
		if int(t.get("trials_per_cell", 0)) < spec.sweep.trials_per_cell:
			warnings.append("belief table %s was fitted at %d trials per cell, the spec asks for %d" % [
				name, int(t.get("trials_per_cell", 0)), spec.sweep.trials_per_cell])

# --- 9. the value grid -------------------------------------------------------

## The grid is loaded once at tick 0 and read on every decision from item 6 on, so
## a missing or misshapen one is a failure. Which RUN it was fitted from is a
## warning: 6.4.3 refits at item boundaries on purpose, and a grid that trails the
## config by one tunable is the normal state between them.
func _check_value_grid() -> void:
	var cfg := SimConfig.load_file("res://configs/baseline.json")
	var names := {cfg.s("ai.xt_table"): true, "xt_seed": true}   # the fallback must always exist
	for name in names.keys():
		var path := "%s/%s.json" % [Value.TABLE_DIR, name]
		var txt := FileAccess.get_file_as_string(path)
		if txt.is_empty():
			failures.append("value grid %s is missing (tools/fit_xt.gd, or ai.xt_table=xt_seed)" % path)
			continue
		var v: Variant = JSON.parse_string(txt)
		if typeof(v) != TYPE_DICTIONARY:
			failures.append("value grid %s is not a JSON object" % path)
			continue
		var t: Dictionary = v
		var dims: Array = t.get("dims", [])
		if dims.size() != 2 or int(dims[0]) != Value.NX or int(dims[1]) != Value.NZ:
			failures.append("value grid %s is %s, this build reads %dx%d (6.4.2)" % [
				path, str(dims), Value.NX, Value.NZ])
			continue
		var cells: Array = t.get("cells", [])
		if cells.size() != Value.CELL_COUNT:
			failures.append("value grid %s has %d cells, its dims describe %d" % [
				path, cells.size(), Value.CELL_COUNT])
			continue
		for i in range(cells.size()):
			var x := float(cells[i])
			if not is_finite(x) or x < 0.0 or x > 1.0:
				failures.append("value grid %s cell %d is %f — not a probability" % [path, i, x])
				break
		# What invalidates a grid is the PINNING it was fitted at, not the config
		# hash. 6.4.3 freezes the grid for the duration of an item's work, so a
		# grid fitted from an older config is the NORMAL state between boundaries
		# and warning about it would cry wolf for the whole of an item. A grid
		# fitted from matches played by a different set of real mechanics is the
		# case that actually means "the boundary has moved, refit".
		if String(t.get("source", "")) == "fit" \
				and String(t.get("run_pinning", "")) != cfg.pinning.describe():
			warnings.append(("value grid %s was fitted at a different pinning than the match config "
				+ "now runs — this is an item boundary, refit it (6.4.3)") % name)
	_check_value_frame()

## The attack-normalised frame is the part of 6.4 that is easy to get subtly
## wrong and impossible to notice: a grid read in the wrong direction still
## returns plausible numbers, and the agent quietly attacks its own goal. A
## rotation and two boxes pin it down.
func _check_value_frame() -> void:
	var cfg := SimConfig.new()
	cfg.set_val("ai.xt_table", "xt_seed")
	var ctx := SimContext.make(cfg, 1, "")
	if not Value.ready(ctx.xt_cells):
		failures.append("value grid xt_seed did not load")
		return
	var p := Vector3(10.0, 0.0, 20.0)
	var rotated := Vector3(Pitch.LENGTH - p.x, 0.0, Pitch.WIDTH - p.z)
	if Value.cell_of(p, 0) != Value.cell_of(rotated, 1):
		failures.append("value grid frame: a point for team 0 and its rotation for team 1 read different cells (6.4.2)")
	var own_box := Vector3(8.0, 0.0, Pitch.HALF_WIDTH)
	var their_box := Vector3(Pitch.LENGTH - 8.0, 0.0, Pitch.HALF_WIDTH)
	for team in [0, 1]:
		var att := their_box if team == 0 else own_box
		var def := own_box if team == 0 else their_box
		if Value.xt(ctx, att, team) <= Value.xt(ctx, def, team):
			failures.append("value grid frame: team %d values its own box at least as highly as the one it attacks" % team)
		if absf(Value.xt(ctx, att, team) - Value.xt_opp(ctx, def, team)) > 1e-6:
			failures.append("value grid frame: xt_opp is not the same point read in the other direction (team %d)" % team)

# --- 1. determinism lint -----------------------------------------------------

func _lint_determinism() -> void:
	var banned := {
		"randf(": "use RngBank.stream(...)",
		"randi(": "use RngBank.stream(...)",
		"randf_range(": "use RngBank.stream(...)",
		"randi_range(": "use RngBank.stream(...)",
		"randfn(": "use RngBank.stream(...)",
		"Time.": "no wall clock inside sim/",
		"OS.": "no OS access inside sim/",
		"Engine.": "no engine state inside sim/",
		"get_process_delta_time": "no engine delta inside sim/",
		"_physics_process": "sim/ is driven by TickDriver, not by the engine",
	}
	for path in _gd_files("sim"):
		var text := FileAccess.get_file_as_string(path)
		var lines := text.split("\n")
		for i in range(lines.size()):
			var line: String = lines[i]
			var code := line.split("#")[0]
			if code.strip_edges().begins_with("##"):
				continue
			for bad in banned.keys():
				if code.contains(bad):
					# RandomNumberGenerator methods reached through a stream are fine
					if bad.begins_with("rand") and (code.contains("r.rand") or code.contains("rng.")
							or code.contains("_streams[") or code.contains("stream(")):
						continue
					failures.append("%s:%d banned in sim/: %s (%s)" % [path, i + 1, bad, banned[bad]])
			# INVARIANT 1: ball position is written only inside sim/mechanics/ball/
			if code.contains("ball.pos =") or code.contains("ball.pos=") or code.contains("b.pos ="):
				if not path.begins_with("res://sim/mechanics/ball/"):
					failures.append("%s:%d writes ball position outside sim/mechanics/ball/ (INVARIANT 1)" % [path, i + 1])
			# INVARIANT 1: no owner field on the ball
			for owner_field in ["ball.owner", "ball.carrier", "possessed_by"]:
				if code.contains(owner_field):
					failures.append("%s:%d ball ownership field (INVARIANT 1): %s" % [path, i + 1, owner_field])
			# INVARIANT 11: the view never writes to the sim, and sim/ never even
			# knows the view exists
			for view_ref in ["view/", "MatchView", "BroadcastCamera", "MatchHud", "Camera3D",
					"MeshInstance3D", "get_viewport"]:
				if code.contains(view_ref):
					failures.append("%s:%d sim/ references presentation code (INVARIANT 11): %s" % [
						path, i + 1, view_ref])
			# INVARIANT 4: the display clock never appears in sim/
			if code.contains("7.5") and not path.ends_with("sim_config.gd") and not path.ends_with("world_state.gd"):
				warnings.append("%s:%d literal 7.5 inside sim/ — is the display clock leaking? (INVARIANT 4)" % [path, i + 1])

# --- 2. attribute registry ---------------------------------------------------

func _check_attributes() -> void:
	# every attribute has at least one declared consumer
	for a in range(Attributes.COUNT):
		if not Attributes.CONSUMERS.has(a) or (Attributes.CONSUMERS[a] as Array).is_empty():
			failures.append("attribute %s has no declared consumer (INVARIANT 12)" % Attributes.name_of(a))

	# what each mechanic's source actually reads — INCLUDING the shared agent code
	# in sim/ai/ that it calls. Item 6 deliberately puts Perception, Belief and
	# Value there rather than duplicating them per mechanic, so a scan that stops
	# at sim/mechanics/<dir> reports a mechanic as not reading an attribute it
	# consumes through a helper. Following the helper is the fix; moving the code
	# back, or deleting the declaration, would both be worse.
	var reads := {}          # mechanic -> {attr: true}
	for m in range(Mechanics.COUNT):
		var dir := "res://sim/mechanics/%s" % Mechanics.dir_of(m)
		if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir)):
			dir = "res://sim/rules"
		for path in _gd_files(dir.replace("res://", "")):
			if dir.ends_with("rules") and not path.get_file().begins_with(Mechanics.dir_of(m)):
				continue
			var text := FileAccess.get_file_as_string(path)
			for helper in _ai_helpers_used(text):
				text += FileAccess.get_file_as_string(helper)
			for a in range(Attributes.COUNT):
				var token := "A.%s" % Attributes.NAMES[a].to_upper()
				if text.contains(token):
					if not reads.has(m):
						reads[m] = {}
					reads[m][a] = true

	# direction 1: everything read is declared
	for m in reads.keys():
		for a in reads[m].keys():
			var declared: Array = Attributes.CONSUMERS.get(a, [])
			if not declared.has(m):
				failures.append("%s reads %s but is not listed as its consumer (INVARIANT 12)" % [
					Mechanics.name_of(m), Attributes.name_of(a)])

	# direction 2: everything declared is read — a warning while the owning item is
	# unbuilt, a failure once it has a real implementation
	for a in Attributes.CONSUMERS.keys():
		for m in Attributes.CONSUMERS[a]:
			var mi := int(m)
			var seen: bool = reads.has(mi) and reads[mi].has(a)
			if seen:
				continue
			if Mechanics.has_real(mi):
				failures.append("%s is declared as a consumer of %s but never reads it" % [
					Mechanics.name_of(mi), Attributes.name_of(int(a))])
			else:
				warnings.append("%s consumes %s once item %d is built" % [
					Mechanics.name_of(mi), Attributes.name_of(int(a)), Mechanics.layer_of(mi)])

## Which sim/ai/ files a mechanic's source calls into, one level deep. One level
## is enough today and the check says so out loud rather than pretending to be a
## call graph: if a helper ever calls a second helper that reads an attribute, the
## scan will report it missing, which is a visible failure rather than a silent
## hole.
func _ai_helpers_used(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	for path in _gd_files("sim/ai"):
		var cls := path.get_file().get_basename()
		var camel := ""
		for part in cls.split("_"):
			camel += String(part).capitalize()
		if text.contains("%s." % camel):
			out.append(path)
	return out

# --- 3. mechanic registry ----------------------------------------------------

func _check_mechanics() -> void:
	var pin := MechanicPinning.implemented_real()
	for e in pin.validate():
		failures.append("default match pinning invalid: %s" % e)
	# the prerequisite DAG must be acyclic and self-consistent
	for m in range(Mechanics.COUNT):
		for r in Mechanics.requires_of(m):
			if Mechanics.layer_of(int(r)) > Mechanics.layer_of(m):
				failures.append("%s requires %s from a later layer" % [
					Mechanics.name_of(m), Mechanics.name_of(int(r))])
			if Mechanics.has_real(m) and not Mechanics.has_real(int(r)):
				failures.append("%s has a real implementation but its prerequisite %s does not" % [
					Mechanics.name_of(m), Mechanics.name_of(int(r))])

# --- 4. scenarios ------------------------------------------------------------

func _check_scenarios() -> void:
	var specs := ScenarioSpec.load_all()
	if specs.is_empty():
		failures.append("no scenarios found")
	for s in specs:
		for e in s.validate():
			failures.append("scenario: %s" % e)
		for w in s.warnings:
			warnings.append("scenario: %s" % w)

# --- 5. all-stub match -------------------------------------------------------

func _all_stub_match() -> void:
	var cfg := SimConfig.load_file("res://configs/stub_baseline.json")
	var t0 := Time.get_ticks_msec()
	var res := MatchRunner.run(cfg, 4242, Cli.git_sha())
	var ms := Time.get_ticks_msec() - t0
	print("all-stub match: %s in %d ms" % [res.summary(), ms])
	if res.ticks < cfg.match_ticks:
		failures.append("all-stub match ended early at tick %d" % res.ticks)
	if res.log.count(EventTypes.TOUCH) < 50:
		failures.append("all-stub match produced almost no touches (%d)" % res.log.count(EventTypes.TOUCH))

# --- 6. replay determinism ---------------------------------------------------

func _replay_determinism() -> void:
	var cfg := SimConfig.load_file("res://configs/baseline.json")
	cfg.match_ticks = 4000
	cfg.half_ticks = 2000
	var rep := Divergence.compare(cfg, cfg.duplicate_config(), 777, 4000)
	print("replay determinism: %s" % rep.describe())
	if rep.diverged:
		failures.append("same seed, same config diverged at tick %d (%s)" % [rep.tick, rep.field])

# --- 7. perf -----------------------------------------------------------------

func _perf() -> void:
	var cfg := SimConfig.load_file("res://configs/baseline.json")
	var ctx := SimContext.make(cfg, 31, "")
	TeamSetup.build(ctx)
	ctx.referee.reset(ctx)
	ctx.world.half = 1
	ctx.mset.restart.setup(ctx, RestartState.Kind.KICKOFF, 0, Pitch.CENTRE, "kickoff")
	var ticks := 3000
	var t0 := Time.get_ticks_usec()
	for i in range(ticks):
		TickDriver.step(ctx)
	var us := Time.get_ticks_usec() - t0
	var realtime := (float(ticks) / 60.0) / (float(us) / 1e6)
	print("perf: %.1f us/tick = %.1fx realtime (budget 150x)" % [float(us) / float(ticks), realtime])
	if realtime < 150.0:
		warnings.append("perf budget missed: %.1fx realtime against a 150x budget (1.10)" % realtime)

# --- helpers -----------------------------------------------------------------

func _gd_files(dir_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	var d := DirAccess.open(ProjectSettings.globalize_path("res://" + dir_path))
	if d == null:
		return out
	for f in d.get_files():
		if f.ends_with(".gd"):
			out.append("res://%s/%s" % [dir_path, f])
	for sub in d.get_directories():
		out.append_array(_gd_files("%s/%s" % [dir_path, sub]))
	return out

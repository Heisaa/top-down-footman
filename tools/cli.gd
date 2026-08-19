class_name Cli
extends RefCounted

## Minimal --flag / --flag=value / --flag value parser shared by the tools.

static func parse(argv: PackedStringArray) -> Dictionary:
	var out := {"_": []}
	var i := 0
	while i < argv.size():
		var a := argv[i]
		if a.begins_with("--"):
			var key := a.substr(2)
			if key.contains("="):
				var parts := key.split("=", true, 1)
				out[parts[0]] = parts[1]
			elif i + 1 < argv.size() and not argv[i + 1].begins_with("--"):
				out[key] = argv[i + 1]
				i += 1
			else:
				out[key] = true
		else:
			out["_"].append(a)
		i += 1
	return out

static func s(args: Dictionary, key: String, def: String = "") -> String:
	return String(args[key]) if args.has(key) and typeof(args[key]) == TYPE_STRING else def

static func i(args: Dictionary, key: String, def: int = 0) -> int:
	return int(String(args[key])) if args.has(key) and typeof(args[key]) == TYPE_STRING else def

static func f(args: Dictionary, key: String, def: float = 0.0) -> float:
	return float(String(args[key])) if args.has(key) and typeof(args[key]) == TYPE_STRING else def

static func b(args: Dictionary, key: String) -> bool:
	return args.has(key)

## Run manifests record the commit a run came from (L2 1.6) — a comparison
## between two runs is only attributable if this is real. Read from .git directly
## rather than shelling out, so it works the same in every forked worker.
##
## The `+dirty` suffix matters more than the sha: a manifest claiming a commit
## while the working tree has moved on is worse than no sha at all.
static func git_sha() -> String:
	var head := FileAccess.get_file_as_string("res://.git/HEAD").strip_edges()
	if head.is_empty():
		return "nogit"
	var sha := head
	if head.begins_with("ref: "):
		var ref := head.substr(5).strip_edges()
		sha = FileAccess.get_file_as_string("res://.git/%s" % ref).strip_edges()
		if sha.is_empty():
			var packed := FileAccess.get_file_as_string("res://.git/packed-refs")
			for line in packed.split("\n"):
				if line.ends_with(" " + ref):
					sha = line.split(" ")[0]
					break
	if sha.is_empty():
		return "nogit"
	return "%s%s" % [sha.substr(0, 10), "+dirty" if _tree_is_dirty() else ""]

## Cheap dirt check: any source file newer than the index means the tree has moved
## since the last commit. Not as exact as `git status`, and it never claims clean
## when it cannot tell.
static func _tree_is_dirty() -> bool:
	var index_time := FileAccess.get_modified_time("res://.git/index")
	if index_time == 0:
		return true
	for dir in ["sim", "tools", "view", "configs", "scenarios"]:
		if _newest_under(dir) > index_time:
			return true
	return false

static func _newest_under(dir_path: String) -> int:
	var newest := 0
	var d := DirAccess.open(ProjectSettings.globalize_path("res://" + dir_path))
	if d == null:
		return 0
	for f in d.get_files():
		if f.ends_with(".gd") or f.ends_with(".json"):
			newest = maxi(newest, FileAccess.get_modified_time("res://%s/%s" % [dir_path, f]))
	for sub in d.get_directories():
		newest = maxi(newest, _newest_under("%s/%s" % [dir_path, sub]))
	return newest

## OS.get_processor_count() reports the HOST's cores, not the quota this process
## is allowed to use. Oversubscribing a cgroup quota does not just fail to help —
## it makes every worker slower in CPU time as they fight over cache and memory
## bandwidth. Measured here: 8 workers on a 4-CPU quota cost 116 s of CPU per
## match against 30 s solo, a 3.8x tax for no extra throughput.
static func effective_cpus() -> int:
	var host := OS.get_processor_count()
	# cgroup v2. sysfs files report a size of zero, so they have to be read line by
	# line — get_file_as_string() trusts the size and comes back empty.
	var v2 := _read_line("/sys/fs/cgroup/cpu.max")
	if not v2.is_empty() and not v2.begins_with("max"):
		var parts := v2.split(" ")
		if parts.size() >= 2 and float(parts[1]) > 0.0:
			return clampi(int(float(parts[0]) / float(parts[1])), 1, host)
	# cgroup v1
	var quota := _read_line("/sys/fs/cgroup/cpu/cpu.cfs_quota_us")
	var period := _read_line("/sys/fs/cgroup/cpu/cpu.cfs_period_us")
	if not quota.is_empty() and float(quota) > 0.0 and float(period) > 0.0:
		return clampi(int(float(quota) / float(period)), 1, host)
	return host

static func _read_line(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var line := f.get_line().strip_edges()
	f.close()
	return line

static func load_config(args: Dictionary) -> SimConfig:
	var path := s(args, "config")
	var cfg := SimConfig.load_file(path) if not path.is_empty() else SimConfig.new()
	if args.has("ticks"):
		cfg.match_ticks = i(args, "ticks")
		cfg.half_ticks = cfg.match_ticks / 2
	if args.has("seed"):
		cfg.seed = i(args, "seed")
	if args.has("urgency"):
		cfg.set_val("restart.urgency", f(args, "urgency", 1.0))
	# 6.4.3: `--xt seed` is the named way back to the hand-entered grid when a
	# fitted one is suspect, without editing a config file to get there
	if args.has("xt"):
		var xt := s(args, "xt")
		cfg.set_val("ai.xt_table", xt if xt.begins_with("xt_") else "xt_%s" % xt)
	# --set key=value (repeatable via commas) overrides any tunable from the CLI:
	# the tuning loop wants this constantly and editing JSON for each step is worse
	if args.has("set"):
		for pair in Cli.s(args, "set").split(","):
			var kv := pair.split("=")
			if kv.size() != 2:
				continue
			var key := kv[0].strip_edges()
			if not SimConfig.DEFAULTS.has(key):
				push_error("unknown tunable: %s" % key)
				continue
			var raw := kv[1].strip_edges()
			if typeof(SimConfig.DEFAULTS[key]) == TYPE_STRING:
				cfg.set_val(key, raw)
			elif raw == "true" or raw == "false":
				cfg.set_val(key, raw == "true")
			else:
				cfg.set_val(key, float(raw))
	if args.has("all-stub"):
		cfg.pinning = MechanicPinning.all_stub()
	if args.has("all-real"):
		cfg.pinning = MechanicPinning.implemented_real()
	return cfg

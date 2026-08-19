class_name EventLog
extends RefCounted

## Append-only event stream; the substrate every metric is computed from (L2 1.4).

var events: Array = []
var header: Dictionary = {}
var enabled: bool = true

func set_header(cfg: SimConfig, seed_used: int, git_sha: String) -> void:
	header = {
		"schema_version": EventTypes.SCHEMA_VERSION,
		"seed": seed_used,
		"config": cfg.config_name,
		"config_hash": cfg.content_hash(),
		"xt_table": cfg.s("ai.xt_table"),
		"pinning": cfg.pinning.describe(),
		"git_sha": git_sha,
		"match_ticks": cfg.match_ticks,
	}

func emit(tick: int, type: String, player: int, team: int, pos: Vector3, data: Dictionary = {}) -> void:
	if not enabled:
		return
	events.append({
		"t": tick,
		"type": type,
		"player": player,
		"team": team,
		"pos": [snappedf(pos.x, 0.01), snappedf(pos.y, 0.01), snappedf(pos.z, 0.01)],
		"data": data,
	})

func count(type: String) -> int:
	var n := 0
	for e in events:
		if e["type"] == type:
			n += 1
	return n

func of_type(type: String) -> Array:
	var out: Array = []
	for e in events:
		if e["type"] == type:
			out.append(e)
	return out

func last_of(type: String) -> Dictionary:
	for i in range(events.size() - 1, -1, -1):
		if events[i]["type"] == type:
			return events[i]
	return {}

func to_jsonl() -> String:
	var lines := PackedStringArray()
	lines.append(JSON.stringify({"header": header}))
	for e in events:
		lines.append(JSON.stringify(e))
	return "\n".join(lines) + "\n"

func write_jsonl(path: String) -> void:
	var dir := path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("cannot write event log: %s" % path)
		return
	f.store_string(to_jsonl())
	f.close()

static func read_jsonl(path: String) -> EventLog:
	var log := EventLog.new()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("cannot read event log: %s" % path)
		return log
	var first := true
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line.is_empty():
			continue
		var v: Variant = JSON.parse_string(line)
		if typeof(v) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = v
		if first and d.has("header"):
			log.header = d["header"]
			first = false
			continue
		first = false
		log.events.append(d)
	f.close()
	return log

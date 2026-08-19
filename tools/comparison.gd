class_name Comparison
extends RefCounted

## L2 1.6 / 1.9 — paired comparison between two immutable runs.
##
## Comparison runs reuse the seed base, so this computes the MEAN OF PER-MATCH
## DIFFERENCES rather than the difference of means. Common random numbers cancel
## most of the match-to-match variance, which is what makes a small batch able to
## see a change at all.
##
## The cross-layer rule from 1.8 is enforced here: when a change is aimed at one
## layer, a metric owned by a lower layer moving outside its interval is reported
## as a VIOLATION, not a result.

static func load_rows(run_dir: String) -> Array:
	var rows: Array = []
	var dir := DirAccess.open(ProjectSettings.globalize_path("res://" + run_dir))
	if dir == null:
		push_error("no such run: %s" % run_dir)
		return rows
	for f in dir.get_files():
		if not f.begins_with("rows_"):
			continue
		var v: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://%s/%s" % [run_dir, f]))
		if typeof(v) == TYPE_DICTIONARY:
			rows.append_array(v["rows"])
	rows.sort_custom(func(a, b): return int(a["seed"]) < int(b["seed"]))
	return rows

static func load_manifest(run_dir: String) -> Dictionary:
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://%s/manifest.json" % run_dir))
	return v if typeof(v) == TYPE_DICTIONARY else {}

static func compare_runs(a_dir: String, b_dir: String, target_layer: int = -1) -> Dictionary:
	var a := load_rows(a_dir)
	var b := load_rows(b_dir)
	var by_seed := {}
	for r in a:
		by_seed[int(r["seed"])] = r
	var pairs: Array = []
	for r in b:
		var s := int(r["seed"])
		if by_seed.has(s):
			pairs.append([by_seed[s], r])
	var out := {
		"a": a_dir,
		"b": b_dir,
		"a_manifest": load_manifest(a_dir),
		"b_manifest": load_manifest(b_dir),
		"paired": pairs.size(),
		"unpaired_a": a.size() - pairs.size(),
		"unpaired_b": b.size() - pairs.size(),
		"target_layer": target_layer,
		"metrics": {},
		"violations": [],
	}
	if pairs.is_empty():
		return out
	for m in Metrics.registry():
		var diffs: Array[float] = []
		var a_vals: Array[float] = []
		var b_vals: Array[float] = []
		for p in pairs:
			var ra: Dictionary = p[0]
			var rb: Dictionary = p[1]
			if not ra.has(m.id) or not rb.has(m.id):
				continue
			a_vals.append(float(ra[m.id]))
			b_vals.append(float(rb[m.id]))
			diffs.append(float(rb[m.id]) - float(ra[m.id]))
		if diffs.is_empty():
			continue
		var n := float(diffs.size())
		var mean_d := 0.0
		for d in diffs:
			mean_d += d
		mean_d /= n
		var var_d := 0.0
		for d in diffs:
			var_d += (d - mean_d) * (d - mean_d)
		var sd_d := sqrt(var_d / maxf(n - 1.0, 1.0))
		var se_d := sd_d / sqrt(n)
		var half := 1.96 * se_d
		var moved := absf(mean_d) > half and half > 0.0
		var entry := {
			"a_mean": _mean(a_vals),
			"b_mean": _mean(b_vals),
			"delta": mean_d,
			"ci95": half,
			"moved": moved,
			"owner_layer": m.owner_layer,
			"klass": Metrics.KLASS_NAMES[m.klass],
			"band": [m.band.x, m.band.y],
			"band_status": Metrics.band_status(m.id, _mean(b_vals), 1.96 * _sd(b_vals) / sqrt(n)),
			"reference_valid": m.reference_valid,
		}
		out["metrics"][m.id] = entry
		if moved and target_layer >= 0 and m.owner_layer < target_layer:
			out["violations"].append({
				"metric": m.id, "owner_layer": m.owner_layer,
				"delta": mean_d, "ci95": half,
				"why": "a change aimed at layer %d moved a layer-%d metric" % [target_layer, m.owner_layer],
			})
	return out

## The neutrality test (1.6): no `preserved` metric moves beyond its paired
## confidence interval.
static func is_neutral(cmp: Dictionary) -> bool:
	for id in cmp["metrics"].keys():
		var e: Dictionary = cmp["metrics"][id]
		if String(e["klass"]) != "preserved":
			continue
		if bool(e["moved"]):
			return false
	return true

static func render_text(cmp: Dictionary) -> String:
	var lines := PackedStringArray()
	lines.append("--- comparison: %s -> %s (%d paired matches) ---" % [cmp["a"], cmp["b"], cmp["paired"]])
	lines.append(_provenance(cmp))
	lines.append("%-26s %9s %9s %9s %9s %-11s %s" % ["metric", "a", "b", "delta", "+-ci95", "class", "flag"])
	var ids: Array = cmp["metrics"].keys()
	ids.sort()
	for id in ids:
		var e: Dictionary = cmp["metrics"][id]
		var flag := ""
		if bool(e["moved"]):
			flag = "MOVED"
		if String(e["band_status"]) == "FAIL":
			flag += " OUT-OF-BAND"
		elif String(e["band_status"]) == "UNDERPOWERED":
			flag += " (underpowered)"
		if not bool(e["reference_valid"]):
			flag += " (not reference-valid)"
		lines.append("%-26s %9.3f %9.3f %9.3f %9.3f %-11s %s" % [
			id, e["a_mean"], e["b_mean"], e["delta"], e["ci95"], e["klass"], flag])
	if not cmp["violations"].is_empty():
		lines.append("")
		lines.append("CROSS-LAYER VIOLATIONS:")
		for v in cmp["violations"]:
			lines.append("  %s (layer %d): %+.3f +- %.3f — %s" % [
				v["metric"], v["owner_layer"], v["delta"], v["ci95"], v["why"]])
	lines.append("")
	lines.append("neutral (no preserved metric moved): %s" % str(is_neutral(cmp)))
	return "\n".join(lines)

## What the two runs were made against. The value grid (6.4.3) is the entry that
## has to be printed rather than merely stored: two runs fitted against different
## grids are not a controlled comparison, and every metric below would still look
## perfectly reasonable.
static func _provenance(cmp: Dictionary) -> String:
	var ma: Dictionary = cmp["a_manifest"]
	var mb: Dictionary = cmp["b_manifest"]
	var lines := PackedStringArray()
	for pair in [["a", ma], ["b", mb]]:
		var m: Dictionary = pair[1]
		lines.append("  %s  config %s  grid %s  sha %s  pinning %s" % [
			pair[0], m.get("config_hash", "?"), m.get("xt_table", "?"),
			m.get("git_sha", "?"), m.get("pinning", "?")])
	var ga := String(ma.get("xt_table", "?"))
	var gb := String(mb.get("xt_table", "?"))
	if ga != gb:
		lines.append("  NOTE: different value grids (%s vs %s) — not a controlled comparison (6.4.3)" % [ga, gb])
	if String(ma.get("pinning", "?")) != String(mb.get("pinning", "?")):
		lines.append("  NOTE: different pinnings — read every row against INVARIANT 8")
	return "\n".join(lines)

static func _mean(v: Array[float]) -> float:
	if v.is_empty():
		return 0.0
	var s := 0.0
	for x in v:
		s += x
	return s / float(v.size())

static func _sd(v: Array[float]) -> float:
	if v.size() < 2:
		return 0.0
	var m := _mean(v)
	var acc := 0.0
	for x in v:
		acc += (x - m) * (x - m)
	return sqrt(acc / float(v.size() - 1))

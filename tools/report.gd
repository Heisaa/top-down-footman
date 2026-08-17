extends SceneTree

## L2 1.9 — comparison report.
##
##   godot --headless --script tools/report.gd -- --a runs/reference-stub --b runs/gate-1000 \
##         --layer 3 --out runs/gate-1000/report.html
##
## Static HTML so runs can be committed, diffed, and looked at months later. Every
## metric side by side with delta, band status, owner layer, and a flag on
## out-of-band or cross-layer movement. Distributions as histograms rather than
## means alone — a mean of 13 shots hides the difference between "every match has
## 13" and "half have 4 and half have 22".

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	var a := Cli.s(args, "a")
	var b := Cli.s(args, "b")
	if a.is_empty() or b.is_empty():
		print("usage: --a <run-dir> --b <run-dir> [--layer N] [--out file.html]")
		quit(1)
		return
	var target_layer := Cli.i(args, "layer", -1)
	var cmp := Comparison.compare_runs(a, b, target_layer)
	print(Comparison.render_text(cmp))
	var out := Cli.s(args, "out", "%s/report.html" % b)
	_write(out, _html(cmp, Comparison.load_rows(a), Comparison.load_rows(b)))
	print("wrote %s" % out)
	quit(0)

func _html(cmp: Dictionary, rows_a: Array, rows_b: Array) -> String:
	var h := PackedStringArray()
	h.append("<!doctype html><meta charset='utf-8'><title>run comparison</title>")
	h.append("<style>body{font:13px/1.5 system-ui,sans-serif;margin:2rem;color:#222}"
		+ "table{border-collapse:collapse;margin:1rem 0}th,td{padding:.3rem .6rem;border-bottom:1px solid #ddd;text-align:right}"
		+ "th:first-child,td:first-child{text-align:left}.moved{background:#fff4d6}.fail{color:#b00}.pass{color:#070}"
		+ ".under{color:#888}.viol{background:#ffe0e0}h2{margin-top:2rem}.bar{display:inline-block;height:9px;background:#69c}"
		+ "small{color:#666}</style>")
	h.append("<h1>Run comparison</h1>")
	h.append("<p><b>A</b> %s &nbsp; <b>B</b> %s &nbsp; paired matches: %d</p>" % [cmp["a"], cmp["b"], cmp["paired"]])
	h.append("<p><small>%s<br>%s</small></p>" % [
		JSON.stringify(cmp["a_manifest"]), JSON.stringify(cmp["b_manifest"])])
	if not cmp["violations"].is_empty():
		h.append("<h2>Cross-layer violations</h2><table><tr><th>metric</th><th>layer</th><th>delta</th><th>ci95</th></tr>")
		for v in cmp["violations"]:
			h.append("<tr class='viol'><td>%s</td><td>%d</td><td>%+.3f</td><td>%.3f</td></tr>" % [
				v["metric"], v["owner_layer"], v["delta"], v["ci95"]])
		h.append("</table>")
	h.append("<h2>Metrics</h2><table><tr><th>metric</th><th>layer</th><th>class</th><th>A</th><th>B</th>"
		+ "<th>delta</th><th>&plusmn;ci95</th><th>band</th><th>status</th></tr>")
	var ids: Array = cmp["metrics"].keys()
	ids.sort()
	for id in ids:
		var e: Dictionary = cmp["metrics"][id]
		var cls := " class='moved'" if bool(e["moved"]) else ""
		var status := String(e["band_status"])
		var scls := "pass"
		if status == "FAIL":
			scls = "fail"
		elif status == "UNDERPOWERED":
			scls = "under"
		var note := "" if bool(e["reference_valid"]) else " <small>(not reference-valid)</small>"
		h.append("<tr%s><td>%s%s</td><td>%d</td><td>%s</td><td>%.3f</td><td>%.3f</td><td>%+.3f</td><td>%.3f</td>"
			% [cls, id, note, e["owner_layer"], e["klass"], e["a_mean"], e["b_mean"], e["delta"], e["ci95"]]
			+ "<td>[%.2f, %.2f]</td><td class='%s'>%s</td></tr>" % [e["band"][0], e["band"][1], scls, status])
	h.append("</table>")
	h.append("<h2>Distributions (run B)</h2>")
	for id in ["goals_per_match", "shots_per_match", "passes_per_match", "possessions_per_match"]:
		h.append(_histogram(id, rows_a, rows_b))
	return "\n".join(h)

func _histogram(id: String, rows_a: Array, rows_b: Array) -> String:
	var vals_b: Array[float] = []
	for r in rows_b:
		if r.has(id):
			vals_b.append(float(r[id]))
	if vals_b.is_empty():
		return ""
	var lo := vals_b[0]
	var hi := vals_b[0]
	for v in vals_b:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	var bins := 12
	var counts := PackedInt32Array()
	counts.resize(bins)
	var span := maxf(hi - lo, 0.0001)
	for v in vals_b:
		counts[clampi(int((v - lo) / span * float(bins)), 0, bins - 1)] += 1
	var max_c := 1
	for c in counts:
		max_c = maxi(max_c, c)
	var h := PackedStringArray()
	h.append("<h3>%s <small>(A mean %.2f, B mean %.2f)</small></h3><table>" % [
		id, _mean_of(rows_a, id), _mean_of(rows_b, id)])
	for i in range(bins):
		var edge := lo + span * float(i) / float(bins)
		h.append("<tr><td>%.2f</td><td><span class='bar' style='width:%dpx'></span> %d</td></tr>" % [
			edge, int(180.0 * float(counts[i]) / float(max_c)), counts[i]])
	h.append("</table>")
	return "\n".join(h)

func _mean_of(rows: Array, id: String) -> float:
	var s := 0.0
	var n := 0
	for r in rows:
		if r.has(id):
			s += float(r[id])
			n += 1
	return 0.0 if n == 0 else s / float(n)

func _write(path: String, text: String) -> void:
	var full := "res://" + path if not path.begins_with("res://") else path
	var dir := full.get_base_dir()
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir)):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var f := FileAccess.open(full, FileAccess.WRITE)
	if f == null:
		push_error("cannot write %s" % full)
		return
	f.store_string(text)
	f.close()

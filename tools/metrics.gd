class_name Metrics
extends RefCounted

## L2 1.8. Every metric declares its owning layer, its band and its compression
## class, plus whether it is a VALID REFERENCE against the frozen stub run (2.9).
##
## The tooling enforces the discipline from the L1 plan: when you tune layer 7, a
## moved layer-3 metric is reported as a violation, not a result.

enum Klass { PRESERVED, COMPRESSED, TARGETED, DIAGNOSTIC }

const KLASS_NAMES: PackedStringArray = ["preserved", "compressed", "targeted", "diagnostic"]

class Metric extends RefCounted:
	var id: String
	var owner_layer: int
	var band: Vector2
	var klass: int
	var reference_valid: bool
	var sd: float          # per-match standard deviation, measured once from a reference run
	var source: String     # "data" | "est." | "design"

	func _init(id_: String, layer: int, band_: Vector2, klass_: int, ref_valid: bool,
			sd_: float, source_: String) -> void:
		id = id_
		owner_layer = layer
		band = band_
		klass = klass_
		reference_valid = ref_valid
		sd = sd_
		source = source_

static var _registry: Array = []

static func registry() -> Array:
	if not _registry.is_empty():
		return _registry
	_registry = [
		Metric.new("goals_per_match", 9, Vector2(3.2, 3.8), Klass.TARGETED, true, 1.85, "design"),
		Metric.new("shots_per_match", 3, Vector2(10.0, 16.0), Klass.COMPRESSED, true, 4.0, "est."),
		Metric.new("shots_on_target_pct", 9, Vector2(0.48, 0.75), Klass.TARGETED, true, 0.13, "policy"),
		Metric.new("conversion", 9, Vector2(0.28, 0.45), Klass.TARGETED, true, 0.12, "policy"),   # moved from preserved: 9.1's inflation dial owns it
		Metric.new("xg_per_shot", 3, Vector2(0.08, 0.14), Klass.PRESERVED, true, 0.04, "data"),
		Metric.new("save_pct", 9, Vector2(0.32, 0.62), Klass.TARGETED, true, 0.15, "policy"),     # ditto — the other side of the same duel
		Metric.new("saves_per_match", 3, Vector2(2.0, 6.0), Klass.COMPRESSED, true, 2.0, "est."),
		Metric.new("pass_completion", 3, Vector2(0.70, 0.86), Klass.PRESERVED, false, 0.06, "est."),
		Metric.new("passes_per_match", 7, Vector2(140.0, 190.0), Klass.COMPRESSED, false, 22.0, "design"),
		Metric.new("possessions_per_match", 7, Vector2(38.0, 54.0), Klass.COMPRESSED, false, 7.0, "design"),
		Metric.new("passes_per_possession", 7, Vector2(3.0, 4.4), Klass.COMPRESSED, false, 0.8, "design"),
		Metric.new("possession_seconds", 7, Vector2(9.0, 16.0), Klass.COMPRESSED, false, 2.5, "design"),
		Metric.new("touches_per_match", 4, Vector2(250.0, 700.0), Klass.DIAGNOSTIC, true, 80.0, "est."),
		Metric.new("deflection_rate", 3, Vector2(0.02, 0.18), Klass.PRESERVED, true, 0.05, "est."),
		Metric.new("tackles_per_match", 4, Vector2(8.0, 40.0), Klass.COMPRESSED, true, 8.0, "est."),
		Metric.new("interceptions_per_match", 4, Vector2(4.0, 55.0), Klass.COMPRESSED, true, 9.0, "est."),
		Metric.new("aerial_duels_per_match", 4, Vector2(1.0, 20.0), Klass.COMPRESSED, true, 5.0, "est."),
		Metric.new("fouls_per_match", 5, Vector2(6.0, 26.0), Klass.COMPRESSED, false, 4.0, "est."),
		Metric.new("fouls_per_contact", 5, Vector2(0.05, 0.40), Klass.PRESERVED, false, 0.08, "est."),   # denominator is TACKLE + CHALLENGE, our own contact population, not a provider's "duels"
		Metric.new("cards_per_match", 5, Vector2(0.0, 5.0), Klass.COMPRESSED, false, 1.5, "est."),
		Metric.new("offsides_per_match", 5, Vector2(0.0, 4.0), Klass.COMPRESSED, false, 1.5, "est."),
		Metric.new("restarts_per_match", 5, Vector2(20.0, 95.0), Klass.COMPRESSED, true, 12.0, "est."),
		Metric.new("dead_ball_share", 5, Vector2(0.05, 0.45), Klass.COMPRESSED, true, 0.08, "design"),
		Metric.new("watchdog_firings", 2, Vector2(0.0, 0.0), Klass.DIAGNOSTIC, true, 0.5, "design"),
		# 6.11.3 adds these two with item 6. Both are DIAGNOSTIC on arrival and both
		# carry 7.10.1's bands, which item 7 is the one held to: the bands are real
		# numbers to steer by now and become a gate when TEAM_SHAPE lands.
		# players_within_15m is the single number that says whether "22 players
		# chasing the ball" has been fixed — 6.7.4 wants <= 7 after item 6, 5-6
		# after item 7. Neither exists in the frozen stub run, so neither is a valid
		# reference against it.
		Metric.new("players_within_15m", 7, Vector2(5.0, 6.0), Klass.DIAGNOSTIC, false, 0.5, "design"),
		Metric.new("possession_to_shot_rate", 7, Vector2(0.26, 0.33), Klass.DIAGNOSTIC, false, 0.03, "design"),
		# Beyond 6.11.3, and the reason is in STATUS: the mean above came back at 4.4
		# on the item-5 reference, against a still-frame read of "8 to 10 routinely".
		# Both can be true, and only the pair says which. Band is a guess and marked
		# as one.
		Metric.new("crowded_tick_share", 7, Vector2(0.0, 0.15), Klass.DIAGNOSTIC, false, 0.05, "est."),
	]
	return _registry

static func get_metric(id: String) -> Metric:
	for m in registry():
		if m.id == id:
			return m
	return null

static func compute_all(log: EventLog, res: MatchResult) -> Dictionary:
	var c := {}
	for t in EventTypes.ALL:
		c[t] = 0
	var xg_sum := 0.0
	var deliberate := 0
	var incidental := 0
	var dead_ticks := 0
	for e in log.events:
		var ty := String(e["type"])
		c[ty] = int(c.get(ty, 0)) + 1
		match ty:
			EventTypes.SHOT:
				xg_sum += float(e["data"].get("xg", 0.0))
			EventTypes.TOUCH:
				if bool(e["data"].get("deliberate", false)):
					deliberate += 1
				else:
					incidental += 1
			EventTypes.RESUME:
				dead_ticks += int(e["data"].get("dead_ticks", 0))
	var shots := float(c[EventTypes.SHOT])
	var goals := float(c[EventTypes.GOAL])
	var saves := float(c[EventTypes.SAVE])
	var passes := float(c[EventTypes.PASS])
	var completed := float(c[EventTypes.PASS_COMPLETE])
	var lost := float(c[EventTypes.PASS_LOST])
	var possessions := float(c[EventTypes.POSSESSION_START])
	var touches := float(deliberate + incidental)
	var tackles := float(c[EventTypes.TACKLE])
	var ticks := maxf(float(res.ticks), 1.0)

	var out := {}
	out["goals_per_match"] = goals
	out["shots_per_match"] = shots
	out["shots_on_target_pct"] = _safe_div(goals + saves, shots)
	out["conversion"] = _safe_div(goals, shots)
	out["xg_per_shot"] = _safe_div(xg_sum, shots)
	out["save_pct"] = _safe_div(saves, saves + goals)
	out["saves_per_match"] = saves
	out["pass_completion"] = _safe_div(completed, completed + lost)
	out["passes_per_match"] = passes
	out["possessions_per_match"] = possessions
	out["passes_per_possession"] = _safe_div(passes, possessions)
	out["possession_seconds"] = _safe_div(ticks / 60.0, possessions)
	out["touches_per_match"] = touches
	out["deflection_rate"] = _safe_div(float(incidental), touches)
	out["tackles_per_match"] = tackles
	out["interceptions_per_match"] = float(c[EventTypes.INTERCEPTION])
	out["aerial_duels_per_match"] = float(c[EventTypes.DUEL_AERIAL])
	out["fouls_per_match"] = float(c[EventTypes.FOUL])
	out["fouls_per_contact"] = _safe_div(float(c[EventTypes.FOUL]), tackles + float(c[EventTypes.CHALLENGE]))
	out["cards_per_match"] = float(c[EventTypes.CARD])
	out["offsides_per_match"] = float(c[EventTypes.OFFSIDE])
	out["restarts_per_match"] = float(c[EventTypes.RESTART])
	out["dead_ball_share"] = clampf(float(dead_ticks) / ticks, 0.0, 1.0)
	out["watchdog_firings"] = float(res.watchdog_firings)
	out["players_within_15m"] = res.players_within_15m
	out["possession_to_shot_rate"] = _safe_div(shots, possessions)
	out["crowded_tick_share"] = res.crowded_tick_share
	return out

static func _safe_div(a: float, b: float) -> float:
	return 0.0 if absf(b) < 1e-9 else a / b

## Expected goals for a shot from a position — the same surface the stub shot
## model is calibrated against (XgSurface).
static func xg_for(pos: Vector3, shooting_team: int) -> float:
	return XgSurface.value(pos, shooting_team)

## Aggregate a set of per-match metric dictionaries into mean / sd / n.
static func aggregate(rows: Array) -> Dictionary:
	var out := {}
	if rows.is_empty():
		return out
	for m in registry():
		var vals: Array[float] = []
		for r in rows:
			if r.has(m.id):
				vals.append(float(r[m.id]))
		if vals.is_empty():
			continue
		var n := float(vals.size())
		var mean := 0.0
		for v in vals:
			mean += v
		mean /= n
		var var_ := 0.0
		for v in vals:
			var_ += (v - mean) * (v - mean)
		var sd := sqrt(var_ / maxf(n - 1.0, 1.0))
		out[m.id] = {"mean": mean, "sd": sd, "n": int(n), "se": sd / sqrt(n)}
	return out

## Resolving power: can a batch of this size see a change of this size?
static func resolvable(metric_id: String, n_matches: int, paired: bool) -> float:
	var m := get_metric(metric_id)
	if m == null:
		return 0.0
	var sd := m.sd
	if paired:
		# common random numbers typically cancel most match-to-match variance
		sd *= 0.32
	return 1.96 * sd / sqrt(maxf(float(n_matches), 1.0))

static func band_status(metric_id: String, mean: float, half_width: float) -> String:
	var m := get_metric(metric_id)
	if m == null:
		return "UNKNOWN"
	var band_width := m.band.y - m.band.x
	if half_width > band_width * 0.75:
		return "UNDERPOWERED"
	if mean < m.band.x or mean > m.band.y:
		return "FAIL"
	return "PASS"

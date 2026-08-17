class_name ScenarioRunner
extends RefCounted

## L3 1.7.5. Trial seeds are hash(seed_base, spec_id, trial_index), so adding
## trials to a scenario does not change the trials already there, and two
## scenarios never share a draw sequence by accident.
##
## Outcome classification reads the EVENT LOG rather than inspecting world state
## at termination — same substrate as match metrics, so a conversion rate means
## the same thing in a scenario and in a full match.

class TrialOutcome extends RefCounted:
	var outcome: String = ""
	var ticks: int = 0
	var seed: int = 0
	var events: Array = []

class ScenarioResult extends RefCounted:
	var spec_id: String = ""
	var pinning: String = ""
	var trials: int = 0
	var counts: Dictionary = {}
	var rates: Dictionary = {}
	var ci: Dictionary = {}
	var band_status: Dictionary = {}
	var mean_ticks: float = 0.0
	var anomalous_seeds: Array = []      # the seeds worth watching (1.7.9)
	var errors: Array[String] = []

	func passed() -> bool:
		for k in band_status.keys():
			if String(band_status[k]) != "PASS":
				return false
		return errors.is_empty()

	func to_dict() -> Dictionary:
		return {
			"spec_id": spec_id, "pinning": pinning, "trials": trials,
			"counts": counts, "rates": rates,
			"ci": _ci_dict(), "band_status": band_status,
			"mean_ticks": mean_ticks, "anomalous_seeds": anomalous_seeds,
			"errors": errors,
		}

	func _ci_dict() -> Dictionary:
		var out := {}
		for k in ci.keys():
			var v: Vector2 = ci[k]
			out[k] = [v.x, v.y]
		return out

var base_config: SimConfig = null

func run(spec: ScenarioSpec, seed_base: int, trials_override: int = 0) -> ScenarioResult:
	var res := ScenarioResult.new()
	res.spec_id = spec.id
	res.pinning = spec.pinning.describe()
	var errs := spec.validate()
	if not errs.is_empty():
		res.errors = errs
		return res
	var n := trials_override if trials_override > 0 else spec.trials
	res.trials = n
	for o in spec.outcomes:
		res.counts[o] = 0
	res.counts["UNCLASSIFIED"] = 0
	var total_ticks := 0
	var by_outcome_seeds := {}
	for k in range(n):
		var trial_seed := RngBank.trial_seed(seed_base, spec.id, k)
		var t := run_one(spec, trial_seed)
		res.counts[t.outcome] = int(res.counts.get(t.outcome, 0)) + 1
		total_ticks += t.ticks
		if not by_outcome_seeds.has(t.outcome):
			by_outcome_seeds[t.outcome] = []
		if by_outcome_seeds[t.outcome].size() < 10:
			by_outcome_seeds[t.outcome].append(trial_seed)
	res.mean_ticks = float(total_ticks) / float(maxi(n, 1))
	for o in res.counts.keys():
		var c := int(res.counts[o])
		res.rates[o] = float(c) / float(maxi(n, 1))
		res.ci[o] = Stats.wilson(c, n)
	for o in spec.bands.keys():
		var band: Vector2 = spec.bands[o]
		var iv: Vector2 = res.ci[o]
		var half := (iv.y - iv.x) * 0.5
		var rate := float(res.rates.get(o, 0.0))
		# a band narrower than the CI reports UNDERPOWERED, never PASS: the harness
		# refuses to certify what it cannot resolve (1.7.6)
		if half > (band.y - band.x) * 0.75:
			res.band_status[o] = "UNDERPOWERED"
		elif rate < band.x or rate > band.y:
			res.band_status[o] = "FAIL"
		else:
			res.band_status[o] = "PASS"
	# the seeds of the least-common outcomes are the ones worth watching
	var outs: Array = res.counts.keys()
	outs.sort_custom(func(a, b): return int(res.counts[a]) < int(res.counts[b]))
	for o in outs:
		if int(res.counts[o]) > 0 and by_outcome_seeds.has(o):
			res.anomalous_seeds.append({"outcome": o, "seeds": by_outcome_seeds[o]})
	return res

func run_one(spec: ScenarioSpec, trial_seed: int) -> TrialOutcome:
	var ctx := build_trial(spec, trial_seed)
	var out := TrialOutcome.new()
	out.seed = trial_seed
	var start_team := Possession.team_in_possession(ctx.world, ctx.cfg)
	var fired := ""
	var limit := 3000
	while ctx.world.tick < limit:
		TickDriver.step(ctx)
		fired = Termination.check(ctx, spec.terminate, 0, start_team, 0)
		if not fired.is_empty():
			break
	out.ticks = ctx.world.tick
	out.events = ctx.log.events
	out.outcome = classify(spec, ctx, fired)
	return out

## Builds the partial world (1.7.2): all 22 players exist, unplaced ones are
## inactive and parked off-pitch, so no system ever learns that partial worlds
## are a thing.
func build_trial(spec: ScenarioSpec, trial_seed: int) -> SimContext:
	var cfg := base_config.duplicate_config() if base_config != null else SimConfig.new()
	cfg.pinning = spec.pinning
	for k in spec.tunables.keys():
		cfg.set_val(String(k), spec.tunables[k])
	cfg.log_events = true
	var ctx := SimContext.make(cfg, trial_seed, "")
	var s := ctx.world
	for i in range(WorldState.PLAYER_COUNT):
		var p: PlayerState = s.players[i]
		p.attrs = Attributes.neutral_block()
		p.deactivate()
	var next_id := [1, 12]
	for pl in spec.placements:
		var p: ScenarioSpec.Placement = pl
		var id := -1
		if p.gk:
			id = 0 if p.team == 0 else 11
		else:
			id = next_id[p.team]
			next_id[p.team] += 1
			if (p.team == 0 and id > 10) or (p.team == 1 and id > 21):
				push_error("%s: too many placements for team %d" % [spec.id, p.team])
				continue
		var ps: PlayerState = s.players[id]
		ps.active = true
		ps.sent_off = false
		ps.is_gk = p.gk
		ps.team = p.team
		ps.role = PlayerState.Role.GK if p.gk else Formation.role_for(mini(id if p.team == 0 else id - 11, 10))
		var j := ctx.rng.jitter(RngBank.Stream.SCENARIO, p.jitter)
		ps.pos = Pitch.clamp_to_pitch(Vector3(p.pos.x + j.x, 0.0, p.pos.z + j.z), 0.5)
		ps.vel = p.velocity
		var fj := ctx.rng.uniform(RngBank.Stream.SCENARIO, -p.facing_jitter_deg, p.facing_jitter_deg)
		ps.facing = deg_to_rad(p.facing_deg + fj)
		ps.home_slot = ps.pos
		ps.stride_phase = ctx.rng.uniform(RngBank.Stream.SCENARIO, 0.0, 1.0)
		ps.stride_adjust = 1.0
		ps.intent = PlayerState.Intent.IDLE
		ps.move_target = ps.pos
		ps.move_speed_frac = 1.0
		ps.touch_lockout = 0
		for a in p.attributes.keys():
			var ai := Attributes.id_of(String(a))
			if ai >= 0:
				ps.attrs[ai] = float(p.attributes[a])
	s.rebuild_active()
	var bj := ctx.rng.jitter(RngBank.Stream.SCENARIO, spec.ball_jitter)
	s.ball.pos = Vector3(spec.ball_pos.x + bj.x, maxf(spec.ball_pos.y, cfg.ball_radius), spec.ball_pos.z + bj.z)
	s.ball.vel = spec.ball_velocity
	s.ball.spin = Vector3.ZERO
	s.ball.last_toucher = -1
	s.ball.last_deliberate_toucher = -1
	s.play_state = WorldState.Play.LIVE
	ctx.referee.reset(ctx)
	return ctx

## Maps the firing predicate plus the trial's events onto one of the scenario's
## declared outcomes.
func classify(spec: ScenarioSpec, ctx: SimContext, fired: String) -> String:
	var ev := ctx.log
	var declared := spec.outcomes
	var shot := ev.count(EventTypes.SHOT) > 0
	var goal := ev.count(EventTypes.GOAL) > 0
	var saved := ev.count(EventTypes.SAVE) > 0
	var foul := ev.count(EventTypes.FOUL) > 0
	var complete := ev.count(EventTypes.PASS_COMPLETE) > 0
	var lost := ev.count(EventTypes.PASS_LOST) > 0

	if goal and declared.has("GOAL"):
		return "GOAL"
	if saved and declared.has("SAVED"):
		return "SAVED"
	if foul and declared.has("FOUL"):
		return "FOUL"
	if shot and declared.has("BLOCKED") and _blocked(ctx):
		return "BLOCKED"
	if shot and declared.has("OFF_TARGET") and fired == "BALL_OUT":
		return "OFF_TARGET"
	if declared.has("COMPLETE") and complete:
		return "COMPLETE"
	if declared.has("INCOMPLETE") and (lost or fired == "BALL_OUT" or fired == "TICK_LIMIT"):
		return "INCOMPLETE"
	if declared.has("RETAINED") and _retained(ctx):
		return "RETAINED"
	if declared.has("LOST"):
		return "LOST"
	if declared.has("NO_SHOT") and not shot:
		return "NO_SHOT"
	if declared.has("WON_ATTACKER") or declared.has("WON_DEFENDER"):
		var w := _first_toucher_team(ctx)
		if w == 0 and declared.has("WON_ATTACKER"):
			return "WON_ATTACKER"
		if w == 1 and declared.has("WON_DEFENDER"):
			return "WON_DEFENDER"
	if shot and declared.has("OFF_TARGET"):
		return "OFF_TARGET"
	if declared.has("RESOLVED") and fired != "TICK_LIMIT":
		return "RESOLVED"
	if declared.has("INCOMPLETE"):
		return "INCOMPLETE"
	if declared.has("UNRESOLVED"):
		return "UNRESOLVED"
	if declared.has(fired):
		return fired
	return "UNCLASSIFIED"

func _blocked(ctx: SimContext) -> bool:
	var seen_shot := false
	var shooter_team := -1
	for e in ctx.log.events:
		if String(e["type"]) == EventTypes.SHOT:
			seen_shot = true
			shooter_team = int(e["team"])
		elif seen_shot and String(e["type"]) == EventTypes.TOUCH:
			if int(e["team"]) != shooter_team and int(e["player"]) >= 0:
				var p: PlayerState = ctx.world.players[int(e["player"])]
				if not p.is_gk:
					return true
	return false

func _retained(ctx: SimContext) -> bool:
	var b := ctx.world.ball
	if b.last_deliberate_toucher < 0:
		return false
	var team := ctx.world.players[b.last_deliberate_toucher].team
	var poss := Possession.team_in_possession(ctx.world, ctx.cfg)
	return poss == team

## Whoever gets the first deliberate touch has won the duel — with or without a
## formal DUEL_AERIAL event, which only fires when two players contest the same
## ball inside one tick.
func _first_toucher_team(ctx: SimContext) -> int:
	for e in ctx.log.events:
		if String(e["type"]) == EventTypes.DUEL_AERIAL:
			return int(e["team"])
	for e in ctx.log.events:
		if String(e["type"]) == EventTypes.TOUCH and bool(e["data"].get("deliberate", false)):
			return int(e["team"])
	return -1

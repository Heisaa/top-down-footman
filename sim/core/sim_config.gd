class_name SimConfig
extends RefCounted

## One flat JSON of tunables (L2 open question, resolved: flat JSON so a run
## manifest can hash it). Defaults live here; config files only override.

const BASE_HZ := 60
const SUBSTEPS_PER_TICK := 4          # 240 Hz ball integration (L2 1.2)
const DECISION_PERIOD := 6            # 10 Hz, staggered by player_id % 6
const DT := 1.0 / 60.0
const SUB_DT := 1.0 / 240.0

const HALF_TICKS := 21600             # 6 real minutes per half
const MATCH_TICKS := 43200            # 12 real minutes = 720 s
const CLOCK_MULTIPLIER := 7.5         # display only (INVARIANT 4)

const DEFAULTS := {
	# --- ball (INVARIANT 7: real constants, never tuned to hit a statistic) ---
	"ball.mass": 0.43,
	"ball.radius": 0.11,
	"ball.area": 0.038,
	"ball.drag_cd": 0.25,
	"ball.magnus_cl": 0.25,
	"ball.air_density": 1.225,
	"ball.restitution_ground": 0.6,
	"ball.restitution_body": 0.4,
	"ball.friction_ground": 0.45,
	"ball.rolling_resistance": 0.10,
	"ball.gravity": 9.81,

	# --- locomotion ---
	"loco.accel_max": 4.0,
	"loco.decel": 6.0,
	"loco.lateral_accel_cap": 5.0,
	"loco.top_speed_lo": 7.5,
	"loco.top_speed_hi": 9.5,
	"loco.backpedal_frac": 0.6,
	"loco.lateral_frac": 0.7,

	# --- strike windows (3.4) ---
	"strike.window_frac": 0.26,
	"strike.scuff_quality": 0.25,
	"strike.stride_period_slow": 0.62,
	"strike.stride_period_fast": 0.25,
	"strike.adjust_gain": 0.10,

	# --- kick model (3.5) ---
	"kick.sigma_base_deg": 2.4,
	"kick.sigma_quality_deg": 9.0,
	"kick.sigma_orientation_deg": 7.0,
	"kick.sigma_pressure_deg": 5.5,
	"kick.sigma_ballspeed_deg": 3.0,
	"kick.sigma_height_deg": 6.0,
	"kick.weak_foot_penalty_deg": 4.0,
	"kick.sigma_shot_per_m": 0.95,
	"kick.skill_span": 1.5,
	"kick.power_sigma": 0.09,
	"kick.max_speed": 32.0,
	"kick.curve_max_spin": 55.0,

	# --- stub kick (2.3) ---
	"stub.pass_sigma_per_m": 0.055,
	"stub.pass_sigma_base": 0.55,
	"stub.shot_on_target_close": 0.62,
	"stub.shot_on_target_far": 0.24,
	"stub.shot_spread_deg": 6.5,
	"stub.first_touch_damp": 0.35,
	"stub.dribble_period": 24,
	"stub.dribble_push": 3.0,
	"stub.tackle_win": 0.45,
	"stub.intercept_contact": 0.65,
	"stub.aerial_win_base": 0.5,
	"stub.gk_save_base": 0.72,
	"stub.gk_save_per_m": 0.011,
	"stub.gk_parry_frac": 0.25,
	"stub.gk_dive_rate": 5.0,
	"stub.gk_reaction": 0.20,
	"stub.gk_set_reach": 0.40,

	# --- first touch (3.6) ---
	"touch.control_radius": 1.15,
	"touch.damp_best": 0.14,
	"touch.damp_worst": 0.72,
	"touch.error_deg": 30.0,
	"touch.height_penalty": 0.55,

	# --- dribble (3.7) ---
	"dribble.push_sprint": 3.6,
	"dribble.push_walk": 0.9,
	"dribble.cadence_strides": 2.0,
	"dribble.error_frac": 0.22,

	# --- header (3.8) ---
	"header.restitution": 0.5,
	"header.power_base": 6.0,
	"header.power_span": 5.0,
	"header.error_deg": 12.0,
	"header.reach_low": 1.7,
	"header.reach_high": 2.5,

	# --- goalkeeper hands (3.9) ---
	"gk.reach_base": 1.9,
	"gk.dive_span": 2.0,
	"gk.reaction_lo": 0.16,
	"gk.reaction_hi": 0.30,
	"gk.parry_speed": 18.0,
	"gk.hold_speed": 11.0,

	# --- contest (item 4) ---
	"contest.pressure_radius": 9.0,
	"contest.tackle_range": 1.2,
	"contest.tackle_impulse": 5.2,
	"contest.shield_penalty": 0.35,
	"contest.commit_margin": 0.35,
	"contest.anticipation_lead": 0.28,

	# --- rules (item 5) ---
	"rules.foul_base": 0.09,
	"rules.foul_speed_term": 0.05,
	"rules.foul_behind_term": 0.28,
	"rules.foul_ball_first_mult": 0.28,
	"rules.card_yellow_threshold": 0.76,
	"rules.card_red_threshold": 0.93,
	"rules.advantage_ticks": 120,
	"rules.offside_enabled": true,
	"rules.referee_error_rate": 0.04,
	"rules.offside_error_rate": 0.005,
	"rules.watchdog_ticks": 300,

	# --- restarts (5.6 / 9.3) ---
	"restart.urgency": 1.0,
	"restart.throw_in_ticks": 90,
	"restart.goal_kick_ticks": 150,
	"restart.corner_ticks": 150,
	"restart.free_kick_ticks": 120,
	"restart.kickoff_ticks": 120,
	"restart.penalty_ticks": 180,
	"restart.dropped_ball_ticks": 60,

	# --- compression policy (item 9) ---
	# Conversion inflation. L1 asks for 3.2-3.8 goals AND 10-16 shots with realistic
	# per-shot rates; those cannot both hold (see level-1.md), and the decision taken
	# is that the GOAL TOTAL wins. This is the single dial that buys it: it makes
	# shots more accurate and keepers cover less, in one place, by one named amount,
	# so the departure is measurable and reversible rather than smeared across the
	# kick and goalkeeper models (INVARIANT 7).
	#
	# 1.0 = the honest physical model, which is what every scenario measures.
	# Match configs set it; see plans/TRADE_REGISTER.md for the magnitude.
	"compression.conversion_inflation": 1.0,

	# --- agent value grid (L3 6.4) ---
	# The xT surface the agent scores options against, by table name under
	# sim/ai/tables/. It is FROZEN for the duration of an item's work and refitted
	# only at item boundaries (INVARIANT 9): a value grid that moves while you tune
	# makes every measurement chase itself. The name is recorded in every run
	# manifest next to config_hash, because two runs fitted against different grids
	# are not comparable and nothing else in the system would notice.
	"ai.xt_table": "xt_seed",

	# --- off-ball agent (L3 6.6 / 6.7) ---
	# Weights on the three terms of the off-ball score. w_shape is item 7's, and
	# item 6 is built and tuned with it at ZERO on purpose: that is the honest
	# demonstration of what off-ball scoring alone does, and the measurement item 7
	# is judged against (6.6.2).
	"ai.w_recv": 1.0,
	"ai.w_pull": 0.010,
	"ai.w_shape": 0.0,
	"ai.w_deny": 1.0,
	# 7.9 knob, 5-25 m; item 9 owns the value, 12 m until then (6.7.3)
	"ai.press_distance": 12.0,
	"ai.press_trigger": 0.55,
	"ai.mark_tightness": 2.0,
	"ai.cover_sigma": 5.0,
	# how close a team-mate's existing option has to be before a candidate is a
	# duplicate of it rather than a new option (6.6.2)
	"ai.dup_sigma": 9.0,
	# 6.5.1 commitment windows, in ticks at 60 Hz
	"ai.commit_off_ball": 72,

	# --- roster generation ---
	"setup.attr_mean": 62.0,
	"setup.attr_sd": 9.0,
	"setup.symmetric_teams": true,

	# --- decisions (stub until item 6) ---
	"decision.shoot_range": 24.0,
	# the angle the goal has to subtend before the stub will shoot; a scenario that
	# is measuring the shot model itself sets it to 0 so the decision layer cannot
	# silently veto the measurement (L3 6.2.2)
	"decision.shoot_min_angle": 0.12,
	"decision.pass_max": 42.0,
	"decision.lane_clear_deg": 12.0,
	"decision.hold_ticks": 12,
	"decision.clear_pressure": 0.45,

	# --- output-changing optimisation levers: shipped disabled (INVARIANT 10) ---
	"opt.decision_lod": false,
	"opt.quantise_positions": false,
	"opt.option_prefilter": false,
	"opt.option_cap": 0,
	# non-output-changing, on by default
	"opt.spatial_grid": true,
	"opt.reach_envelope_cache": true,
}

var seed: int = 1
var tunables: Dictionary = {}
var pinning: MechanicPinning = MechanicPinning.implemented_real()
var match_ticks: int = MATCH_TICKS
var half_ticks: int = HALF_TICKS
var config_name: String = "default"
var log_events: bool = true
var snapshot_period: int = 60

## Baked hot values (1.10, levers 1 and 6). Every one of these is read dozens of
## times per tick; a Dictionary lookup plus a Variant conversion for each was the
## single largest cost in the loop. bake() is called whenever tunables change, and
## the values are otherwise immutable for the life of a run.
var ball_mass: float
var ball_radius: float
var ball_area: float
var ball_cd: float
var ball_cl: float
var air_density: float
var rest_ground: float
var rest_body: float
var fric_ground: float
var roll_res: float
var gravity: float
var loco_accel_max: float
var loco_decel: float
var lat_cap: float
var top_lo: float
var top_hi: float
var backpedal_frac: float
var lateral_frac: float
var stride_slow: float
var stride_fast: float
var strike_window: float
var scuff_quality: float
var pressure_radius: float
var shot_accuracy_mult: float
var gk_coverage_mult: float

func _init() -> void:
	tunables = DEFAULTS.duplicate(true)
	bake()

func bake() -> void:
	ball_mass = f("ball.mass")
	ball_radius = f("ball.radius")
	ball_area = f("ball.area")
	ball_cd = f("ball.drag_cd")
	ball_cl = f("ball.magnus_cl")
	air_density = f("ball.air_density")
	rest_ground = f("ball.restitution_ground")
	rest_body = f("ball.restitution_body")
	fric_ground = f("ball.friction_ground")
	roll_res = f("ball.rolling_resistance")
	gravity = f("ball.gravity")
	loco_accel_max = f("loco.accel_max")
	loco_decel = f("loco.decel")
	lat_cap = f("loco.lateral_accel_cap")
	top_lo = f("loco.top_speed_lo")
	top_hi = f("loco.top_speed_hi")
	backpedal_frac = f("loco.backpedal_frac")
	lateral_frac = f("loco.lateral_frac")
	stride_slow = f("strike.stride_period_slow")
	stride_fast = f("strike.stride_period_fast")
	strike_window = f("strike.window_frac")
	scuff_quality = f("strike.scuff_quality")
	pressure_radius = f("contest.pressure_radius")
	# split the inflation evenly between the two sides of the duel, so neither the
	# shooter nor the keeper carries the whole distortion
	var inflation := maxf(f("compression.conversion_inflation"), 0.01)
	shot_accuracy_mult = 1.0 / sqrt(inflation)
	gk_coverage_mult = 1.0 / sqrt(inflation)

func f(key: String) -> float:
	return float(tunables[key])

func i(key: String) -> int:
	return int(tunables[key])

func b(key: String) -> bool:
	return bool(tunables[key])

func s(key: String) -> String:
	return String(tunables[key])

func set_val(key: String, v: Variant) -> void:
	tunables[key] = v
	bake()

func duplicate_config() -> SimConfig:
	var c := SimConfig.new()
	c.seed = seed
	c.tunables = tunables.duplicate(true)
	c.pinning = MechanicPinning.new()
	c.pinning.default_mode = pinning.default_mode
	c.pinning.overrides = pinning.overrides.duplicate()
	c.match_ticks = match_ticks
	c.half_ticks = half_ticks
	c.config_name = config_name
	c.log_events = log_events
	c.snapshot_period = snapshot_period
	c.bake()
	return c

static func load_file(path: String) -> SimConfig:
	var cfg := SimConfig.new()
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		push_error("config not found or empty: %s" % path)
		return cfg
	var d: Variant = JSON.parse_string(txt)
	if typeof(d) != TYPE_DICTIONARY:
		push_error("config is not a JSON object: %s" % path)
		return cfg
	cfg.config_name = path.get_file().get_basename()
	cfg.apply_dict(d)
	cfg.bake()
	return cfg

func apply_dict(d: Dictionary) -> void:
	for k in d.keys():
		var key := String(k)
		match key:
			"seed":
				seed = int(d[k])
			"match_ticks":
				match_ticks = int(d[k])
			"half_ticks":
				half_ticks = int(d[k])
			"mechanics":
				pinning = MechanicPinning.from_dict(d[k])
			"tunables":
				var t: Dictionary = d[k]
				for tk in t.keys():
					if not DEFAULTS.has(String(tk)):
						push_warning("unknown tunable in config: %s" % tk)
					tunables[String(tk)] = t[tk]
			_:
				if DEFAULTS.has(key):
					tunables[key] = d[k]
	bake()

## Stable hash over everything that can change sim output — recorded in run manifests.
func content_hash() -> String:
	var keys: Array = tunables.keys()
	keys.sort()
	var parts := PackedStringArray()
	for k in keys:
		parts.append("%s=%s" % [k, str(tunables[k])])
	parts.append("pin=%d" % pinning.hash_id())
	parts.append("ticks=%d" % match_ticks)
	return String.num_uint64(hash(":".join(parts)), 16)

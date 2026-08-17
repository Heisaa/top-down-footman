class_name Referee
extends RefCounted

## Orchestrates item 5: fouls from contact records, advantage, cards, restarts,
## timekeeping — plus the item 2 watchdog, which stays as a safety net for the
## life of the project so that a rising watchdog rate is a visible regression
## signal rather than a silent absorption (2.7 / 5.10).

var last_touch_tick: int = 0
var match_over: bool = false
var pending_foul: Dictionary = {}       # {decision, snapshot, started_tick, ball_x}
var _poss_team: int = -1
var _poss_start_tick: int = 0
var _poss_candidate: int = -1
var _poss_candidate_since: int = 0
var _forced_whistle_slack := 600

func reset(ctx: SimContext) -> void:
	last_touch_tick = ctx.world.tick
	match_over = false
	pending_foul = {}
	_poss_team = -1
	_poss_start_tick = 0
	_poss_candidate = -1
	_poss_candidate_since = 0

func note_touch(ctx: SimContext, _pid: int, _deliberate: bool) -> void:
	last_touch_tick = ctx.world.tick

func on_play_resumed(ctx: SimContext) -> void:
	# the watchdog measures time since the ball was last PLAYED, so a long restart
	# must not count against it
	last_touch_tick = ctx.world.tick

func tick(ctx: SimContext) -> void:
	_process_contacts(ctx)
	_advantage(ctx)
	# dead ball first: a ball that has just left play has resolved itself, and the
	# watchdog is a DEADLOCK detector, not a bookkeeper for long clearances
	_handle_dead_ball(ctx)
	_watchdog(ctx)
	_possession_events(ctx)
	_clock(ctx)

# --- fouls -------------------------------------------------------------------

func _process_contacts(ctx: SimContext) -> void:
	if ctx.contacts.is_empty():
		return
	for rec in ctx.contacts:
		var d := ctx.mset.foul.judge(ctx, rec)
		if not d.is_foul:
			continue
		if not pending_foul.is_empty():
			continue
		if d.penalty or ctx.world.play_state != WorldState.Play.LIVE:
			_award_foul(ctx, d, false)
			return
		# 5.4: hold the whistle and see whether the fouled team keeps going
		pending_foul = {
			"decision": d,
			"snapshot": ctx.world.snapshot(),
			"started_tick": ctx.world.tick,
			"ball_x": ctx.world.ball.pos.x,
			"team": ctx.world.players[d.victim].team,
		}
		return

func _advantage(ctx: SimContext) -> void:
	if pending_foul.is_empty():
		return
	var s := ctx.world
	var d: FoulDecision = pending_foul["decision"]
	var team := int(pending_foul["team"])
	var elapsed := s.tick - int(pending_foul["started_tick"])
	var dir := Pitch.attack_dir(team)
	var progressed := (s.ball.pos.x - float(pending_foul["ball_x"])) * dir

	var lost := false
	if s.play_state != WorldState.Play.LIVE:
		lost = not ctx.goal_scored
	else:
		var poss := Possession.team_in_possession(s, ctx.cfg)
		lost = poss >= 0 and poss != team

	if ctx.goal_scored or progressed > 8.0:
		_play_advantage(ctx, d)
		return
	if lost:
		_rewind_and_award(ctx, d)
		return
	if elapsed >= ctx.cfg.i("rules.advantage_ticks"):
		var poss2 := Possession.team_in_possession(s, ctx.cfg)
		if poss2 == team:
			_play_advantage(ctx, d)
		else:
			_rewind_and_award(ctx, d)

func _play_advantage(ctx: SimContext, d: FoulDecision) -> void:
	var s := ctx.world
	ctx.emit(EventTypes.ADVANTAGE, d.offender, s.players[d.offender].team, d.pos,
		{"victim": d.victim})
	ctx.emit(EventTypes.FOUL, d.offender, s.players[d.offender].team, d.pos,
		{"victim": d.victim, "advantage": true, "severity": snappedf(d.severity, 0.01)})
	Cards.apply(ctx, d.offender, d.card)
	pending_foul = {}

func _rewind_and_award(ctx: SimContext, d: FoulDecision) -> void:
	var s := ctx.world
	# The only rewind in the sim (5.4). The clock does not rewind: the elapsed
	# ticks become stoppage time.
	var now := s.tick
	var elapsed := now - int(pending_foul["started_tick"])
	s.restore_from(pending_foul["snapshot"])
	s.tick = now
	s.stoppage_ticks += elapsed
	pending_foul = {}
	_award_foul(ctx, d, true)

func _award_foul(ctx: SimContext, d: FoulDecision, rewound: bool) -> void:
	var s := ctx.world
	var offending_team := s.players[d.offender].team
	ctx.emit(EventTypes.FOUL, d.offender, offending_team, d.pos,
		{"victim": d.victim, "advantage": false, "rewound": rewound,
		 "penalty": d.penalty, "severity": snappedf(d.severity, 0.01)})
	Cards.apply(ctx, d.offender, d.card)
	var kind := RestartState.Kind.PENALTY if d.penalty else RestartState.Kind.FREE_KICK
	var pos := d.pos
	if d.penalty:
		pos = Pitch.penalty_spot(offending_team)
	ctx.request_dead_ball(kind, 1 - offending_team, pos, "foul")

# --- watchdog ----------------------------------------------------------------

func _watchdog(ctx: SimContext) -> void:
	var s := ctx.world
	if s.play_state != WorldState.Play.LIVE:
		return
	var since := s.tick - last_touch_tick
	var limit: int = ctx.cfg.i("rules.watchdog_ticks")
	# A ball travelling untouched is play, not a deadlock: a long clearance can
	# easily run five seconds. The deadlock case is a ball nobody is reaching, so
	# the short limit applies to a slow ball and a longer hard limit to any ball.
	if since < limit:
		return
	if s.ball.vel.length() > 1.5 and since < limit * 3:
		return
	ctx.watchdog_firings += 1
	ctx.emit(EventTypes.WATCHDOG, -1, -1, s.ball.pos, {"since": last_touch_tick})
	ctx.request_dead_ball(RestartState.Kind.DROPPED_BALL, _nearest_team(ctx), s.ball.pos, "watchdog")
	last_touch_tick = s.tick

func _nearest_team(ctx: SimContext) -> int:
	var f := Possession.favourite(ctx.world, ctx.cfg)
	return ctx.world.players[f].team if f >= 0 else 0

# --- dead ball ---------------------------------------------------------------

func _handle_dead_ball(ctx: SimContext) -> void:
	if not ctx.dead_ball_pending:
		return
	var s := ctx.world
	var info := ctx.dead_ball
	var kind := int(info["kind"])
	var team := int(info["team"])
	var pos: Vector3 = info["pos"]
	var reason := String(info["reason"])

	if reason == "goal":
		var scoring := int(info.get("scoring_team", 0))
		var scorer := -1
		var own_goal := false
		if not ctx.pending_shot.is_empty() and int(ctx.pending_shot["team"]) == scoring:
			scorer = int(ctx.pending_shot["player"])
		elif s.ball.last_deliberate_toucher >= 0:
			scorer = s.ball.last_deliberate_toucher
			own_goal = s.players[scorer].team != scoring
		if scoring == 0:
			s.score.x += 1
		else:
			s.score.y += 1
		ctx.emit(EventTypes.GOAL, scorer, scoring, pos,
			{"own_goal": own_goal, "score": [s.score.x, s.score.y]})
		ctx.pending_shot = {}
	else:
		ctx.emit(EventTypes.OUT_OF_PLAY, s.ball.last_toucher,
			s.players[s.ball.last_toucher].team if s.ball.last_toucher >= 0 else -1,
			pos, {"kind": RestartState.KIND_NAMES[kind], "reason": reason})

	s.play_state = WorldState.Play.DEAD
	ctx.mset.restart.setup(ctx, kind, team, pos, reason)
	ctx.dead_ball_pending = false

# --- possession bookkeeping --------------------------------------------------

func _possession_events(ctx: SimContext) -> void:
	var s := ctx.world
	if s.play_state != WorldState.Play.LIVE or s.tick % 6 != 0:
		return
	var t := Possession.team_in_possession(s, ctx.cfg)
	if t < 0:
		return
	# a possession is a spell of play, not a per-tick reading of who is marginally
	# closer to a loose ball: the new team has to hold it before it counts
	if t != _poss_candidate:
		_poss_candidate = t
		_poss_candidate_since = s.tick
		return
	if t == _poss_team or s.tick - _poss_candidate_since < 45:
		return
	_poss_team = t
	_poss_start_tick = s.tick
	ctx.emit(EventTypes.POSSESSION_START, s.ball.last_deliberate_toucher, t, s.ball.pos, {})

# --- clock -------------------------------------------------------------------

func _clock(ctx: SimContext) -> void:
	var s := ctx.world
	if s.play_state != WorldState.Play.LIVE:
		# stoppage accrues from dead-ball duration, compressed the same way the
		# restarts themselves are (5.7 / 9.3), and capped so a scrappy match cannot
		# run away with the clock
		s.stoppage_ticks = mini(s.stoppage_ticks + 1, int(ctx.cfg.half_ticks * 0.25))
	var elapsed := s.tick - s.half_start_tick
	var target := ctx.cfg.half_ticks + s.stoppage_ticks
	if elapsed < target:
		return
	# 5.7: the whistle cannot blow during an active attacking possession — a real
	# convention, and one that materially helps the late-drama metric (9.9).
	if elapsed < target + _forced_whistle_slack and not _may_blow(ctx):
		return
	if s.half == 1:
		ctx.emit(EventTypes.HALF_TIME, -1, -1, s.ball.pos, {"score": [s.score.x, s.score.y]})
		s.half = 2
		s.half_start_tick = s.tick
		s.stoppage_ticks = 0
		s.play_state = WorldState.Play.DEAD
		ctx.mset.restart.setup(ctx, RestartState.Kind.KICKOFF, 1, Pitch.CENTRE, "half_time")
	else:
		ctx.emit(EventTypes.FULL_TIME, -1, -1, s.ball.pos, {"score": [s.score.x, s.score.y]})
		match_over = true

func _may_blow(ctx: SimContext) -> bool:
	var s := ctx.world
	if s.play_state != WorldState.Play.LIVE:
		return true
	var t := Possession.team_in_possession(s, ctx.cfg)
	if t < 0:
		return true
	var attacking_third := (s.ball.pos.x > Pitch.LENGTH - 35.0) if t == 0 else (s.ball.pos.x < 35.0)
	return not attacking_third

class_name SimContext
extends RefCounted

## Everything a system needs, passed explicitly. No globals, no singletons — a
## second simulation in the same process must not be able to disturb this one.

var cfg: SimConfig
var rng: RngBank
var world: WorldState
var log: EventLog
var mset: MechanicSet
var referee: Referee

## Per-tick scratch, cleared by TickDriver.
var contacts: Array[ContactRecord] = []
var dead_ball_pending: bool = false
var dead_ball: Dictionary = {}      # {kind, team, pos, reason}
var goal_scored: bool = false

## Open play threads, used to attribute pass outcomes and saves to their origin.
var pending_pass: Dictionary = {}
var pending_shot: Dictionary = {}

## Diagnostics that batch metrics read directly rather than from the event log.
var watchdog_firings: int = 0
var ticks_run: int = 0

static func make(cfg_: SimConfig, seed_: int, git_sha: String = "") -> SimContext:
	var c := SimContext.new()
	c.cfg = cfg_
	c.rng = RngBank.new(seed_)
	c.world = WorldState.new()
	c.log = EventLog.new()
	c.log.enabled = cfg_.log_events
	c.log.set_header(cfg_, seed_, git_sha)
	c.mset = MechanicSet.resolve(cfg_.pinning)
	c.referee = Referee.new()
	# 6.4.3: one grid, named by the config, loaded once at the top of a run and
	# frozen for its duration. Loading here rather than lazily in the first
	# decision means a missing or misshapen grid is an error at tick 0, not a
	# silently-zero value surface 40 minutes into a batch.
	Value.use(cfg_.s("ai.xt_table"))
	return c

func clear_tick_scratch() -> void:
	contacts.clear()
	dead_ball_pending = false
	dead_ball = {}
	goal_scored = false

func emit(type: String, player: int, team: int, pos: Vector3, data: Dictionary = {}) -> void:
	log.emit(world.tick, type, player, team, pos, data)

func request_dead_ball(kind: int, team: int, pos: Vector3, reason: String) -> void:
	# First one wins: a ball can only leave play once per tick.
	if dead_ball_pending:
		return
	dead_ball_pending = true
	dead_ball = {"kind": kind, "team": team, "pos": pos, "reason": reason}

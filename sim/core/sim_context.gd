class_name SimContext
extends RefCounted

## Everything a system needs, passed explicitly. No globals, no singletons — a
## second simulation in the same process must not be able to disturb this one.

var cfg: SimConfig
var rng: RngBank
## The value grid this run scores against (6.4). Per context, not static: two
## worlds in one process may legitimately carry different grids.
var xt_cells: PackedFloat32Array = PackedFloat32Array()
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

## Off-ball coordination scratch (6.1.3): all of it rebuilt on a fixed tick phase
## before any player decides, so nothing a decision reads depends on the order the
## decisions happened to run in.
var threat: PackedFloat32Array = PackedFloat32Array()   # 6.6.2, per player
var threat_carrier: int = -1
var mark_of: PackedInt32Array = PackedInt32Array()      # 6.7.2, defender -> opponent
var presser: PackedInt32Array = PackedInt32Array()      # 6.7.3, per team, -1 = nobody
var claims: Claims = Claims.new()                        # 6.6.5

## Perception cache (6.9): one believed position and velocity per observer per
## target, refreshed at most once per tick per pair. It lives here rather than in
## a static so two matches in one process cannot disturb each other, and it is
## scratch — never snapshotted, because a rewind re-observes rather than
## remembering what it used to believe.
var belief_pos: PackedVector3Array = PackedVector3Array()
var belief_vel: PackedVector3Array = PackedVector3Array()
var belief_tick: PackedInt32Array = PackedInt32Array()

## Diagnostics that batch metrics read directly rather than from the event log.
var watchdog_firings: int = 0
var ticks_run: int = 0
## Crowding around the ball (6.7.4): summed over LIVE ticks, divided at the end.
## The 3.10 read found 8-10 players inside 15 m of the ball by eye; this is that
## observation as a number, measured on the item-5 reference BEFORE item 6
## changes anything, which is the only way it can be a before-and-after.
var crowd_sum: float = 0.0
var crowd_ticks: int = 0
## ...and the share of live ticks where that count reaches 8, because the mean and
## the still-frame read are different statistics and 3.10's complaint was about
## the second one.
var crowd_peak_ticks: int = 0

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
	c.threat.resize(WorldState.PLAYER_COUNT)
	c.mark_of.resize(WorldState.PLAYER_COUNT)
	c.mark_of.fill(-1)
	c.presser.resize(2)
	c.presser.fill(-1)
	var pairs := WorldState.PLAYER_COUNT * WorldState.PLAYER_COUNT
	c.belief_pos.resize(pairs)
	c.belief_vel.resize(pairs)
	c.belief_tick.resize(pairs)
	c.belief_tick.fill(-1)
	# 6.4.3: one grid, named by the config, loaded once at the top of a run and
	# frozen for its duration. Loading here rather than lazily in the first
	# decision means a missing or misshapen grid is an error at tick 0, not a
	# silently-zero value surface 40 minutes into a batch.
	c.xt_cells = Value.load_cells(cfg_.s("ai.xt_table"))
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

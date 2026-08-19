class_name PlayerState
extends RefCounted

## Pure data. No Nodes, no signals. Identity is the int index into
## WorldState.players (0-10 home, 11-21 away, 0 and 11 are goalkeepers).

enum Role { GK, DEF, MID, FWD }

## What the player is currently trying to do with/without the ball. Set by the
## decision layer (item 6, stubbed until then), consumed by locomotion and by
## the ball contact dispatcher.
enum Intent { IDLE, PURSUE, RECEIVE, KICK, DRIBBLE, TACKLE, HEAD, GK_SAVE,
	SUPPORT, MARK, RESTART_TAKE, RESTART_WAIT }

const CAPSULE_RADIUS := 0.32
const CAPSULE_HEIGHT := 1.82

var id: int = 0
var team: int = 0
var active: bool = true
var is_gk: bool = false
var role: int = Role.MID

var pos: Vector3 = Vector3.ZERO
var vel: Vector3 = Vector3.ZERO
var facing: float = 0.0              # radians, 0 = +x
var attrs: PackedFloat32Array = Attributes.neutral_block()

var stride_phase: float = 0.0        # 0..1 within the stride cycle (3.4)
var stride_adjust: float = 1.0       # transient stride-rate modulation ("adjusting your feet")

var intent: int = Intent.IDLE
var move_target: Vector3 = Vector3.ZERO
var move_speed_frac: float = 1.0
var arrive: bool = false             # settle onto the target rather than running through it
var kick_intent: KickIntent = null
var intent_tick: int = -1
var commit_target: int = -1          # receiver / opponent this intent is aimed at
var pursue_until: int = -1           # commitment window: a chase is not re-decided every tick

## What this player last decided and until when (L3 6.1.2). Derived FROM by
## intent / move_target / kick_intent above, never an authority over them.
var decision: Decision = Decision.new()

var home_slot: Vector3 = Vector3.ZERO
var last_touch_tick: int = -100
var touch_lockout: int = 0           # ticks before this player may contact the ball again
var challenge_cooldown: int = 0      # ticks before this player's next body challenge is recorded

var reach_bonus: float = 0.0         # extra contact radius (goalkeeper dive extent, 3.9)
var jump_t: float = 0.0              # >0 while airborne
var jump_vy: float = 0.0
var head_height: float = 0.0         # extra reach height from a jump, metres

var yellow_cards: int = 0
var sent_off: bool = false

func attr(a: int) -> float:
	return attrs[a]

func attr01(a: int) -> float:
	return attrs[a] * 0.01

func set_attr(a: int, v: float) -> void:
	attrs[a] = v

func opponent_team() -> int:
	return 1 - team

func speed() -> float:
	return vel.length()

func facing_vec() -> Vector3:
	return Vector3(cos(facing), 0.0, sin(facing))

## Contact volume centre for ball collision (capsule mid-height).
func capsule_centre() -> Vector3:
	return Vector3(pos.x, CAPSULE_HEIGHT * 0.5, pos.z)

func head_top() -> float:
	return CAPSULE_HEIGHT + head_height

func copy_from(o: PlayerState) -> void:
	id = o.id
	team = o.team
	active = o.active
	is_gk = o.is_gk
	role = o.role
	pos = o.pos
	vel = o.vel
	facing = o.facing
	attrs = o.attrs.duplicate()
	stride_phase = o.stride_phase
	stride_adjust = o.stride_adjust
	intent = o.intent
	move_target = o.move_target
	move_speed_frac = o.move_speed_frac
	arrive = o.arrive
	kick_intent = o.kick_intent.duplicate_intent() if o.kick_intent != null else null
	intent_tick = o.intent_tick
	commit_target = o.commit_target
	pursue_until = o.pursue_until
	decision.copy_from(o.decision)
	home_slot = o.home_slot
	last_touch_tick = o.last_touch_tick
	touch_lockout = o.touch_lockout
	challenge_cooldown = o.challenge_cooldown
	reach_bonus = o.reach_bonus
	jump_t = o.jump_t
	jump_vy = o.jump_vy
	head_height = o.head_height
	yellow_cards = o.yellow_cards
	sent_off = o.sent_off

func deactivate() -> void:
	# INVARIANT 5: partial worlds deactivate players, never shorten the array.
	# Inert players are parked far off-pitch so accidental interaction is obvious.
	active = false
	pos = Vector3(pos.x, -100.0, pos.z)
	vel = Vector3.ZERO
	intent = Intent.IDLE
	kick_intent = null
	decision.clear()

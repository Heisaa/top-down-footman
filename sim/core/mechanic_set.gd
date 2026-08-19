class_name MechanicSet
extends RefCounted

## L3 1.7.7. Resolution happens once per run into statically typed fields — no
## dictionary lookup or Variant dispatch on the per-tick path (1.10, lever 1).

var pinning: MechanicPinning
var errors: Array[String] = []

var kick: KickResolver
var first_touch: FirstTouchResolver
var dribble: DribbleResolver
var header: HeaderResolver
var gk_hands: GkHandsResolver
var interception: InterceptionResolver
var tackle: TackleResolver
var shield: ShieldResolver
var ground_duel: GroundDuelResolver
var aerial_duel: AerialDuelResolver
var loose_ball: LooseBallResolver
var offside: OffsideRule
var foul: FoulRule
var restart: RestartRule
var off_ball: OffBallResolver
var on_ball: OnBallDecisionResolver
var gk_positioning: GkPositioningResolver

## Layers 7-9 and the set pieces have no interface yet; they are registered so the
## pinning DAG and the CI attribute check are complete (see NoopMechanic).
var inactive: Dictionary = {}

static func resolve(p: MechanicPinning) -> MechanicSet:
	var m := MechanicSet.new()
	m.pinning = p
	m.errors = p.validate()
	for e in m.errors:
		push_error("invalid pinning: %s" % e)

	m.kick = KickPhysical.new() if p.is_real(Mechanics.M.KICK) else KickStub.new()
	m.first_touch = FirstTouchPhysical.new() if p.is_real(Mechanics.M.FIRST_TOUCH) else FirstTouchStub.new()
	m.dribble = DribblePhysical.new() if p.is_real(Mechanics.M.DRIBBLE) else DribbleStub.new()
	m.header = HeaderPhysical.new() if p.is_real(Mechanics.M.HEADER) else HeaderStub.new()
	m.gk_hands = GkHandsPhysical.new() if p.is_real(Mechanics.M.GK_HANDS) else GkHandsStub.new()
	m.interception = InterceptionReal.new() if p.is_real(Mechanics.M.INTERCEPTION) else InterceptionStub.new()
	m.tackle = TackleReal.new() if p.is_real(Mechanics.M.TACKLE) else TackleStub.new()
	m.shield = ShieldReal.new() if p.is_real(Mechanics.M.SHIELD) else ShieldStub.new()
	m.ground_duel = GroundDuelReal.new() if p.is_real(Mechanics.M.GROUND_DUEL) else GroundDuelStub.new()
	m.aerial_duel = AerialDuelReal.new() if p.is_real(Mechanics.M.AERIAL_DUEL) else AerialDuelStub.new()
	m.loose_ball = LooseBallReal.new() if p.is_real(Mechanics.M.LOOSE_BALL) else LooseBallStub.new()
	m.offside = OffsideReal.new() if p.is_real(Mechanics.M.OFFSIDE) else OffsideStub.new()
	m.foul = FoulReal.new() if p.is_real(Mechanics.M.FOUL) else FoulStub.new()
	m.restart = RestartReal.new() if p.is_real(Mechanics.M.RESTART) else RestartCrude.new()
	m.off_ball = OffBallReal.new() if p.is_real(Mechanics.M.OFF_BALL) else OffBallStub.new()
	# the other two item-6 mechanics have no real implementation yet; validate()
	# rejects pinning them real, so these are always the stubs
	m.on_ball = OnBallDecisionStub.new()
	m.gk_positioning = GkPositioningStub.new()
	for mech in [Mechanics.M.TEAM_SHAPE, Mechanics.M.PRESS, Mechanics.M.PHASE,
			Mechanics.M.SET_PIECE_CORNER, Mechanics.M.SET_PIECE_FK, Mechanics.M.SET_PIECE_THROW,
			Mechanics.M.SET_PIECE_PEN, Mechanics.M.STAMINA, Mechanics.M.MOMENTUM,
			Mechanics.M.SUBSTITUTION]:
		m.inactive[mech] = NoopMechanic.for_mechanic(mech)
	return m

func describe() -> String:
	return pinning.describe()

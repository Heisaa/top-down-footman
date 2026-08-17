class_name EventTypes
extends RefCounted

## L2 1.4. Adding a type is additive; changing one bumps SCHEMA_VERSION in the
## match header.

const SCHEMA_VERSION := 1

const KICKOFF := "KICKOFF"
const TOUCH := "TOUCH"                 # every ball contact, deflections included
const PASS := "PASS"
const PASS_COMPLETE := "PASS_COMPLETE"
const PASS_LOST := "PASS_LOST"
const SHOT := "SHOT"
const GOAL := "GOAL"
const SAVE := "SAVE"
const TACKLE := "TACKLE"
const CHALLENGE := "CHALLENGE"
const INTERCEPTION := "INTERCEPTION"
const DUEL_AERIAL := "DUEL_AERIAL"
const DUEL_GROUND := "DUEL_GROUND"
const FOUL := "FOUL"
const CARD := "CARD"
const OFFSIDE := "OFFSIDE"
const OUT_OF_PLAY := "OUT_OF_PLAY"
const RESTART := "RESTART"
const RESUME := "RESUME"
const SUB := "SUB"
const PHASE_CHANGE := "PHASE_CHANGE"
const WATCHDOG := "WATCHDOG"
const HALF_TIME := "HALF_TIME"
const FULL_TIME := "FULL_TIME"
const ADVANTAGE := "ADVANTAGE"
const POSSESSION_START := "POSSESSION_START"

const ALL: PackedStringArray = [
	KICKOFF, TOUCH, PASS, PASS_COMPLETE, PASS_LOST, SHOT, GOAL, SAVE, TACKLE,
	CHALLENGE, INTERCEPTION, DUEL_AERIAL, DUEL_GROUND, FOUL, CARD, OFFSIDE, OUT_OF_PLAY,
	RESTART, RESUME, SUB, PHASE_CHANGE, WATCHDOG, HALF_TIME, FULL_TIME, ADVANTAGE,
	POSSESSION_START,
]

class_name FoulDecision
extends RefCounted

enum Card { NONE, YELLOW, RED }

var is_foul: bool = false
var offender: int = -1
var victim: int = -1
var severity: float = 0.0
var card: int = Card.NONE
var penalty: bool = false
var pos: Vector3 = Vector3.ZERO

static func no_foul() -> FoulDecision:
	return FoulDecision.new()

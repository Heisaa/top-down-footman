class_name MatchResult
extends RefCounted

var seed: int = 0
var config_hash: String = ""
var config_name: String = ""
var pinning: String = ""
var score: Vector2i = Vector2i.ZERO
var ticks: int = 0
var watchdog_firings: int = 0
var players_within_15m: float = 0.0
var crowded_tick_share: float = 0.0
var log: EventLog = null
var metrics: Dictionary = {}

func summary() -> String:
	return "seed=%d %d-%d ticks=%d watchdog=%d" % [seed, score.x, score.y, ticks, watchdog_firings]

func to_dict() -> Dictionary:
	return {
		"seed": seed,
		"config": config_name,
		"config_hash": config_hash,
		"pinning": pinning,
		"score": [score.x, score.y],
		"ticks": ticks,
		"watchdog": watchdog_firings,
		"metrics": metrics,
	}

class_name Termination
extends RefCounted

## L3 1.7.4 — standard predicates, composed with OR; the first to fire ends the
## trial and labels the outcome.

enum Term { GOAL, BALL_OUT, GK_HOLDS, BALL_STOPPED, POSSESSION_CHANGED,
	ENTERED_ZONE, LEFT_ZONE, TICK_LIMIT, SHOT_TAKEN, TOUCH_COUNT }

const NAMES: PackedStringArray = ["GOAL", "BALL_OUT", "GK_HOLDS", "BALL_STOPPED",
	"POSSESSION_CHANGED", "ENTERED_ZONE", "LEFT_ZONE", "TICK_LIMIT", "SHOT_TAKEN", "TOUCH_COUNT"]

static func id_of(n: String) -> int:
	return NAMES.find(n.to_upper())

static func name_of(t: int) -> String:
	return NAMES[t] if t >= 0 and t < NAMES.size() else "?"

## Returns the firing predicate's name, or "" while the trial should continue.
static func check(ctx: SimContext, spec_terms: Array, start_tick: int, start_team: int,
		events_from: int) -> String:
	var s := ctx.world
	for t in spec_terms:
		var kind := int(t["kind"])
		match kind:
			Term.GOAL:
				if _emitted(ctx, EventTypes.GOAL, events_from):
					return "GOAL"
			Term.BALL_OUT:
				if _emitted(ctx, EventTypes.OUT_OF_PLAY, events_from):
					return "BALL_OUT"
			Term.GK_HOLDS:
				if _emitted_with(ctx, EventTypes.TOUCH, events_from, "how", "gk_hold"):
					return "GK_HOLDS"
			Term.SHOT_TAKEN:
				if _emitted(ctx, EventTypes.SHOT, events_from):
					return "SHOT_TAKEN"
			Term.BALL_STOPPED:
				# with a free ball, "stopped" means slow AND nobody in reach —
				# otherwise it fires mid-dribble. It also cannot fire before the
				# ball has been played at all, or every scenario ends at tick 1.
				if s.ball.last_touch_tick >= 0 and s.ball.vel.length() < 0.35:
					var fav := Possession.favourite(s, ctx.cfg)
					if fav < 0 or Reach.time_to_point_cached(fav, s.ball.pos) > 1.5:
						return "BALL_STOPPED"
			Term.POSSESSION_CHANGED:
				var team := Possession.team_in_possession(s, ctx.cfg)
				if team >= 0 and start_team >= 0 and team != start_team:
					return "POSSESSION_CHANGED"
			Term.TOUCH_COUNT:
				var want := int(t.get("arg", 3))
				if _count(ctx, EventTypes.TOUCH, events_from) >= want:
					return "TOUCH_COUNT"
			Term.ENTERED_ZONE:
				var z: Array = t.get("arg", [])
				if z.size() >= 4 and _in_zone(s.ball.pos, z):
					return "ENTERED_ZONE"
			Term.LEFT_ZONE:
				var z2: Array = t.get("arg", [])
				if z2.size() >= 4 and not _in_zone(s.ball.pos, z2):
					return "LEFT_ZONE"
			Term.TICK_LIMIT:
				if s.tick - start_tick >= int(t.get("arg", 300)):
					return "TICK_LIMIT"
	return ""

static func _in_zone(p: Vector3, z: Array) -> bool:
	return p.x >= float(z[0]) and p.x <= float(z[2]) and p.z >= float(z[1]) and p.z <= float(z[3])

static func _emitted(ctx: SimContext, type: String, from: int) -> bool:
	for i in range(from, ctx.log.events.size()):
		if String(ctx.log.events[i]["type"]) == type:
			return true
	return false

static func _emitted_with(ctx: SimContext, type: String, from: int, key: String, value: String) -> bool:
	for i in range(from, ctx.log.events.size()):
		var e: Dictionary = ctx.log.events[i]
		if String(e["type"]) == type and String(e["data"].get(key, "")) == value:
			return true
	return false

static func _count(ctx: SimContext, type: String, from: int) -> int:
	var n := 0
	for i in range(from, ctx.log.events.size()):
		if String(ctx.log.events[i]["type"]) == type:
			n += 1
	return n

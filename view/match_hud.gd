class_name MatchHud
extends CanvasLayer

## Scoreboard, clock and a rolling event feed. The clock here is the ONLY place
## the x7.5 multiplier is allowed to appear (INVARIANT 4): it is a display value,
## computed from ticks, and nothing in sim/ reads it.

var _score: Label
var _feed: Label
var _seen_events := 0
var _lines: PackedStringArray = PackedStringArray()

func _ready() -> void:
	layer = 10
	_score = _label(17, Vector2(18, 10))
	_feed = _label(11, Vector2(18, 560))
	_feed.modulate = Color(1, 1, 1, 0.8)

func _label(size: int, pos: Vector2) -> Label:
	var l := Label.new()
	l.position = pos
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 5)
	add_child(l)
	return l

func update_from(ctx: SimContext, speed: float, paused: bool) -> void:
	var s := ctx.world
	var game_seconds := s.display_seconds()
	var state: String = ["LIVE", "DEAD", "SETUP"][s.play_state]
	_score.text = "%d - %d    %02d:%02d  H%d   %s%s   x%.2f   tick %d\n%s" % [
		s.score.x, s.score.y, int(game_seconds) / 60, int(game_seconds) % 60, s.half,
		state, "  (paused)" if paused else "", speed, s.tick,
		"real %5.1fs  x%.1f inflation  %d real mechanics" % [float(s.tick) / 60.0,
			ctx.cfg.f("compression.conversion_inflation"), ctx.cfg.pinning.real_ids().size()]]
	while _seen_events < ctx.log.events.size():
		var e: Dictionary = ctx.log.events[_seen_events]
		_seen_events += 1
		var type: String = String(e["type"])
		if type == EventTypes.TOUCH or type == EventTypes.POSSESSION_START:
			continue
		_lines.append("%5d  %-14s p%-3d %s" % [e["t"], type, e["player"],
			JSON.stringify(e["data"]).substr(0, 46)])
		if _lines.size() > 8:
			_lines.remove_at(0)
	_feed.text = "\n".join(_lines)

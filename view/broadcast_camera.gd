class_name BroadcastCamera
extends Node3D

## L2 10: the broadcast camera, built early because it is the instrument every
## other item is judged with. It reads world state and nothing else.
##
## Three modes: BROADCAST (touchline, follows the ball, widens when play is
## spread), OVERHEAD (tactical, the shape view) and TIGHT (close on the ball, for
## looking at contacts).

enum Mode { BROADCAST, OVERHEAD, TIGHT }

const SIDELINE_Z := Pitch.WIDTH + 34.0

var mode: int = Mode.BROADCAST

var camera: Camera3D
var _look := Pitch.CENTRE
var _eye := Vector3(Pitch.HALF_LENGTH, 40.0, SIDELINE_Z)

func _ready() -> void:
	camera = Camera3D.new()
	camera.fov = 62.0
	camera.far = 400.0
	add_child(camera)
	camera.current = true

func cycle_mode() -> void:
	mode = (mode + 1) % 3

func follow(s: WorldState, delta: float) -> void:
	var ball := s.ball.pos
	var spread := _play_spread(s)
	var want_eye := _eye
	var want_look := _look
	match mode:
		Mode.BROADCAST:
			# Track the ball along the touchline, and back off as play spreads out.
			# The camera sits high and looks DOWN across the pitch: a low camera puts
			# half the frame in the sky and squashes everything that matters into a
			# band, which is exactly what makes play unreadable.
			var x := clampf(ball.x, 22.0, Pitch.LENGTH - 22.0)
			var height := 45.0 + spread * 0.5
			var back := 24.0 + spread * 0.4
			# far touchline, so team 0 (which attacks +x) attacks to the right of
			# frame — the usual way round for reading a match
			want_eye = Vector3(lerpf(Pitch.HALF_LENGTH, x, 0.85), height, Pitch.WIDTH + back)
			want_look = Vector3(lerpf(Pitch.HALF_LENGTH, ball.x, 0.9), 0.0,
				lerpf(Pitch.HALF_WIDTH, ball.z, 0.35) + 5.0)
		Mode.OVERHEAD:
			want_eye = Vector3(Pitch.HALF_LENGTH, 86.0, Pitch.HALF_WIDTH + 0.1)
			want_look = Pitch.CENTRE
		Mode.TIGHT:
			want_eye = Vector3(ball.x - 6.0, 7.0, ball.z + 15.0)
			want_look = Vector3(ball.x, 0.8, ball.z)
	# exponential smoothing: a broadcast camera lags the ball, it does not snap
	var k := 1.0 - exp(-delta * (2.2 if mode != Mode.TIGHT else 5.0))
	_eye = _eye.lerp(want_eye, k)
	_look = _look.lerp(want_look, k)
	camera.global_position = _eye
	camera.look_at(_look, Vector3.UP)

## Standard deviation of outfield positions along the pitch — how stretched the
## game is right now.
func _play_spread(s: WorldState) -> float:
	var n := 0
	var mean := 0.0
	for i in s.active_ids:
		mean += s.players[i].pos.x
		n += 1
	if n == 0:
		return 20.0
	mean /= float(n)
	var acc := 0.0
	for i in s.active_ids:
		var d := s.players[i].pos.x - mean
		acc += d * d
	return sqrt(acc / float(n))

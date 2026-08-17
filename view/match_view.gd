extends Node3D

## The viewer. INVARIANT 11: this reads the simulation and never writes to it.
## `sim/` has no dependency on anything in `view/` — the dependency points one
## way, and the only thing this node does to the sim is call TickDriver.step,
## which is exactly the "driver Node's _physics_process" of L2 1.2.
##
## Placeholder-capsule fidelity, deliberately (2.10 criterion 5): the point is to
## be able to WATCH a match and judge whether the free ball reads as football or
## as pinball (3.10), not to look good.
##
##   ./run-view.sh                                   # watch a match
##   ./run-view.sh -- --seed 12 --speed 2
##   ./run-view.sh -- --shots-out runs/frames --shot-every 120 --auto-quit 60
##
## Keys: space pause · . step one tick · , step one second · [ ] speed
##       c camera · r restart · s screenshot · esc quit

const TEAM_COLOURS := [Color(0.85, 0.25, 0.25), Color(0.25, 0.45, 0.9)]
const GK_COLOURS := [Color(0.95, 0.75, 0.2), Color(0.3, 0.85, 0.55)]

var ctx: SimContext
var cfg: SimConfig
var seed_used: int = 1
var paused := false
var speed := 1.0
var _tick_accumulator := 0.0

var _players: Array[Node3D] = []
var _facings: Array[Node3D] = []
var _ball: Node3D
var _highlight: Node3D
var _ball_marker: Node3D
var _trail: Array[Node3D] = []
var _trail_head := 0
var _camera: BroadcastCamera
var _hud: MatchHud
var _shots_out := ""
var _shot_every := 0
var _auto_quit := 0.0
var _elapsed := 0.0
var _shot_index := 0

func _ready() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	cfg = Cli.load_config(args)
	seed_used = Cli.i(args, "seed", 7)
	speed = Cli.f(args, "speed", 1.0)
	_shots_out = Cli.s(args, "shots-out")
	_shot_every = Cli.i(args, "shot-every", 0)
	_auto_quit = Cli.f(args, "auto-quit", 0.0)

	_build_world()
	_build_pitch()
	_build_actors()
	_camera = BroadcastCamera.new()
	add_child(_camera)
	var cam_arg := Cli.s(args, "camera", "broadcast")
	_camera.mode = {"broadcast": BroadcastCamera.Mode.BROADCAST,
		"overhead": BroadcastCamera.Mode.OVERHEAD,
		"tight": BroadcastCamera.Mode.TIGHT}.get(cam_arg, BroadcastCamera.Mode.BROADCAST)
	_hud = MatchHud.new()
	add_child(_hud)
	_start_match()

func _start_match() -> void:
	ctx = SimContext.make(cfg, seed_used, "")
	TeamSetup.build(ctx)
	ctx.referee.reset(ctx)
	ctx.world.half = 1
	ctx.mset.restart.setup(ctx, RestartState.Kind.KICKOFF, 0, Pitch.CENTRE, "kickoff")
	_sync()

# --- scene construction ------------------------------------------------------

func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.35, 0.52, 0.68)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.75, 0.8, 0.85)
	e.ambient_light_energy = 0.55
	env.environment = e
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-62.0, 35.0, 0.0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	add_child(sun)

func _build_pitch() -> void:
	var grass := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(Pitch.LENGTH + 12.0, Pitch.WIDTH + 12.0)
	grass.mesh = pm
	grass.position = Vector3(Pitch.HALF_LENGTH, 0.0, Pitch.HALF_WIDTH)
	grass.material_override = _mat(Color(0.16, 0.42, 0.18))
	add_child(grass)

	# mown stripes, purely so motion across the pitch is readable
	for i in range(10):
		var stripe := MeshInstance3D.new()
		var sm := PlaneMesh.new()
		sm.size = Vector2(Pitch.LENGTH / 10.0, Pitch.WIDTH)
		stripe.mesh = sm
		stripe.position = Vector3(Pitch.LENGTH * (float(i) + 0.5) / 10.0, 0.005, Pitch.HALF_WIDTH)
		stripe.material_override = _mat(Color(0.18, 0.46, 0.20) if i % 2 == 0 else Color(0.15, 0.40, 0.17))
		add_child(stripe)

	_line(Vector3(0, 0, 0), Vector3(Pitch.LENGTH, 0, 0))
	_line(Vector3(0, 0, Pitch.WIDTH), Vector3(Pitch.LENGTH, 0, Pitch.WIDTH))
	_line(Vector3(0, 0, 0), Vector3(0, 0, Pitch.WIDTH))
	_line(Vector3(Pitch.LENGTH, 0, 0), Vector3(Pitch.LENGTH, 0, Pitch.WIDTH))
	_line(Vector3(Pitch.HALF_LENGTH, 0, 0), Vector3(Pitch.HALF_LENGTH, 0, Pitch.WIDTH))
	_circle(Pitch.CENTRE, Pitch.CENTRE_CIRCLE_R)
	for team in [0, 1]:
		var gx := Pitch.goal_line_x(team)
		var dir := Pitch.attack_dir(team)
		var pd := Pitch.PENALTY_DEPTH
		var pw := Pitch.PENALTY_HALF_WIDTH
		_line(Vector3(gx, 0, Pitch.HALF_WIDTH - pw), Vector3(gx + dir * pd, 0, Pitch.HALF_WIDTH - pw))
		_line(Vector3(gx, 0, Pitch.HALF_WIDTH + pw), Vector3(gx + dir * pd, 0, Pitch.HALF_WIDTH + pw))
		_line(Vector3(gx + dir * pd, 0, Pitch.HALF_WIDTH - pw), Vector3(gx + dir * pd, 0, Pitch.HALF_WIDTH + pw))
		var sd := Pitch.SIX_YARD_DEPTH
		var sw := Pitch.SIX_YARD_HALF_WIDTH
		_line(Vector3(gx, 0, Pitch.HALF_WIDTH - sw), Vector3(gx + dir * sd, 0, Pitch.HALF_WIDTH - sw))
		_line(Vector3(gx, 0, Pitch.HALF_WIDTH + sw), Vector3(gx + dir * sd, 0, Pitch.HALF_WIDTH + sw))
		_line(Vector3(gx + dir * sd, 0, Pitch.HALF_WIDTH - sw), Vector3(gx + dir * sd, 0, Pitch.HALF_WIDTH + sw))
		_goal_frame(team)

func _build_actors() -> void:
	for i in range(WorldState.PLAYER_COUNT):
		var body := MeshInstance3D.new()
		var cm := CapsuleMesh.new()
		cm.radius = PlayerState.CAPSULE_RADIUS
		cm.height = PlayerState.CAPSULE_HEIGHT
		body.mesh = cm
		var team := 0 if i < 11 else 1
		var is_gk := i == 0 or i == 11
		body.material_override = _mat(GK_COLOURS[team] if is_gk else TEAM_COLOURS[team])
		add_child(body)
		_players.append(body)

		# facing marker: a flat wedge on the ground, so body orientation is legible
		var nose := MeshInstance3D.new()
		var nm := BoxMesh.new()
		nm.size = Vector3(0.7, 0.03, 0.18)
		nose.mesh = nm
		nose.material_override = _mat(Color(1, 1, 1, 0.85))
		add_child(nose)
		_facings.append(nose)

	_ball = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = Pitch.BALL_RADIUS
	sm.height = Pitch.BALL_RADIUS * 2.0
	(_ball as MeshInstance3D).mesh = sm
	(_ball as MeshInstance3D).material_override = _mat(Color(0.98, 0.98, 0.98))
	add_child(_ball)

	_ball_marker = MeshInstance3D.new()
	var bmk := TorusMesh.new()
	bmk.inner_radius = 0.30
	bmk.outer_radius = 0.42
	(_ball_marker as MeshInstance3D).mesh = bmk
	(_ball_marker as MeshInstance3D).material_override = _mat(Color(1.0, 1.0, 1.0, 0.5))
	add_child(_ball_marker)

	# Ball trail: the last ~2.5 s of ball positions. This is the single most useful
	# thing in the viewer for the 3.10 question — whether the ball pings between
	# players or travels — because it puts the answer in one frame instead of
	# requiring video.
	for i in range(36):
		var dot := MeshInstance3D.new()
		var dm := SphereMesh.new()
		dm.radius = 0.10
		dm.height = 0.20
		dot.mesh = dm
		var fade := 1.0 - float(i) / 36.0
		dot.material_override = _mat(Color(1.0, 0.85, 0.35, 0.25 + 0.5 * fade))
		dot.visible = false
		add_child(dot)
		_trail.append(dot)

	# ring under whoever last deliberately played the ball — the derived
	# possession query made visible, and nothing more than that
	_highlight = MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.55
	tm.outer_radius = 0.72
	(_highlight as MeshInstance3D).mesh = tm
	(_highlight as MeshInstance3D).material_override = _mat(Color(1.0, 0.95, 0.4))
	add_child(_highlight)

# --- loop --------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_elapsed += delta
	if not paused and not ctx.referee.match_over:
		_tick_accumulator += speed
		var steps := int(_tick_accumulator)
		_tick_accumulator -= float(steps)
		for i in range(mini(steps, 60)):
			TickDriver.step(ctx)
			if ctx.referee.match_over:
				break
	_sync()
	_camera.follow(ctx.world, delta)
	_hud.update_from(ctx, speed, paused)
	if _shot_every > 0 and ctx.world.tick / _shot_every > _shot_index:
		_shot_index = ctx.world.tick / _shot_every
		_screenshot()
	if _auto_quit > 0.0 and _elapsed > _auto_quit:
		get_tree().quit(0)

## Read sim state onto the meshes. One direction only.
func _sync() -> void:
	var s := ctx.world
	for i in range(WorldState.PLAYER_COUNT):
		var p: PlayerState = s.players[i]
		var body := _players[i]
		var nose := _facings[i]
		if not p.active:
			body.visible = false
			nose.visible = false
			continue
		body.visible = true
		nose.visible = true
		# a stride bob driven by simulated speed and stride phase — animation is
		# an output of the sim, never an input (INVARIANT 11)
		var bob := sin(p.stride_phase * TAU) * 0.045 * clampf(p.speed() / 6.0, 0.0, 1.0)
		body.position = Vector3(p.pos.x, PlayerState.CAPSULE_HEIGHT * 0.5 + p.head_height + bob, p.pos.z)
		var lean := clampf(p.speed() / 9.0, 0.0, 1.0) * 0.16
		body.rotation = Vector3(lean * cos(p.facing), -p.facing, lean * sin(p.facing) * -1.0)
		nose.position = Vector3(p.pos.x, 0.02, p.pos.z) + p.facing_vec() * 0.45
		nose.rotation = Vector3(0.0, -p.facing, 0.0)
	_ball.position = s.ball.pos
	_ball_marker.position = Vector3(s.ball.pos.x, 0.04, s.ball.pos.z)
	if s.tick % 4 == 0 and not _trail.is_empty():
		var dot := _trail[_trail_head]
		_trail_head = (_trail_head + 1) % _trail.size()
		dot.position = Vector3(s.ball.pos.x, maxf(s.ball.pos.y, 0.06), s.ball.pos.z)
		dot.visible = true
	var last := s.ball.last_deliberate_toucher
	if last >= 0 and s.players[last].active:
		_highlight.visible = true
		_highlight.position = Vector3(s.players[last].pos.x, 0.03, s.players[last].pos.z)
	else:
		_highlight.visible = false

# --- input -------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match (event as InputEventKey).keycode:
		KEY_SPACE:
			paused = not paused
		KEY_PERIOD:
			paused = true
			TickDriver.step(ctx)
			_sync()
		KEY_COMMA:
			paused = true
			for i in range(60):
				TickDriver.step(ctx)
			_sync()
		KEY_BRACKETLEFT:
			speed = maxf(0.125, speed * 0.5)
		KEY_BRACKETRIGHT:
			speed = minf(32.0, speed * 2.0)
		KEY_C:
			_camera.cycle_mode()
		KEY_R:
			_start_match()
		KEY_S:
			_screenshot()
		KEY_ESCAPE:
			get_tree().quit(0)

func _screenshot() -> void:
	var dir := _shots_out if not _shots_out.is_empty() else "runs/frames"
	var abs_dir := ProjectSettings.globalize_path("res://" + dir)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("%s/t%06d.png" % [abs_dir, ctx.world.tick])

# --- helpers -----------------------------------------------------------------

func _mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.9
	if c.a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m

func _line(a: Vector3, b: Vector3, width: float = 0.12) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	var d := b - a
	bm.size = Vector3(maxf(d.length(), width), 0.02, width)
	mi.mesh = bm
	mi.position = (a + b) * 0.5 + Vector3(0.0, 0.01, 0.0)
	mi.rotation = Vector3(0.0, -atan2(d.z, d.x), 0.0)
	mi.material_override = _mat(Color(0.95, 0.95, 0.95))
	add_child(mi)

func _circle(centre: Vector3, radius: float) -> void:
	var segments := 40
	for i in range(segments):
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		_line(centre + Vector3(cos(a0), 0, sin(a0)) * radius,
			centre + Vector3(cos(a1), 0, sin(a1)) * radius)

func _goal_frame(team_defending: int) -> void:
	var gx := Pitch.goal_line_x(team_defending)
	var dir := Pitch.attack_dir(team_defending)
	var z0 := Pitch.HALF_WIDTH - Pitch.GOAL_HALF
	var z1 := Pitch.HALF_WIDTH + Pitch.GOAL_HALF
	for z in [z0, z1]:
		var post := MeshInstance3D.new()
		var pm := CylinderMesh.new()
		pm.top_radius = 0.06
		pm.bottom_radius = 0.06
		pm.height = Pitch.GOAL_HEIGHT
		post.mesh = pm
		post.position = Vector3(gx, Pitch.GOAL_HEIGHT * 0.5, z)
		post.material_override = _mat(Color.WHITE)
		add_child(post)
	var bar := MeshInstance3D.new()
	var bmm := BoxMesh.new()
	bmm.size = Vector3(0.12, 0.12, Pitch.GOAL_WIDTH)
	bar.mesh = bmm
	bar.position = Vector3(gx, Pitch.GOAL_HEIGHT, Pitch.HALF_WIDTH)
	bar.material_override = _mat(Color.WHITE)
	add_child(bar)
	var net := MeshInstance3D.new()
	var nb := BoxMesh.new()
	nb.size = Vector3(1.8, Pitch.GOAL_HEIGHT, Pitch.GOAL_WIDTH)
	net.mesh = nb
	net.position = Vector3(gx - dir * 0.9, Pitch.GOAL_HEIGHT * 0.5, Pitch.HALF_WIDTH)
	net.material_override = _mat(Color(1, 1, 1, 0.18))
	add_child(net)

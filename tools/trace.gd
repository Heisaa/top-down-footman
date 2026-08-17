extends SceneTree

## Development trace: prints a line every N ticks so the ball's behaviour is
## legible without a viewer.

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	var cfg := Cli.load_config(args)
	var seed := Cli.i(args, "seed", 1)
	var every := Cli.i(args, "every", 60)
	var ticks := Cli.i(args, "ticks", 1200)
	var ctx := SimContext.make(cfg, seed, "")
	TeamSetup.build(ctx)
	ctx.referee.reset(ctx)
	ctx.world.half = 1
	ctx.mset.restart.setup(ctx, RestartState.Kind.KICKOFF, 0, Pitch.CENTRE, "kickoff")
	for t in range(ticks):
		TickDriver.step(ctx)
		if ctx.world.tick % every == 0:
			var s := ctx.world
			var fav := Possession.favourite(s, cfg)
			var poss := Possession.team_in_possession(s, cfg)
			print("t=%5d state=%d ball=(%5.1f,%4.2f,%5.1f) v=%5.2f fav=%2d poss=%d intent=%d last=%d" % [
				s.tick, s.play_state, s.ball.pos.x, s.ball.pos.y, s.ball.pos.z, s.ball.vel.length(),
				fav, poss, s.players[fav].intent if fav >= 0 else -1, s.ball.last_deliberate_toucher])
	quit(0)

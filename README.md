# footman-3

A 3D football match simulation in Godot 4 (GDScript). This repository currently
contains **items 1–5** of `plans/level-1.md` — the deterministic sim core and
validation toolkit, the stubbed vertical slice, the physical layer, contest and
possession, and the rules/referee/restart layer — plus **item 6 in progress**:
the belief pipeline, the xT value grid, perception, and off-ball movement
(`OFF_BALL`) real.

`ON_BALL_DECISION`, `GK_POSITIONING` and items 7–10 (team shape, set pieces,
compression tuning, presentation) are **not** implemented. Their mechanics exist
in the registry so that pinning, the prerequisite DAG and the CI attribute check
are complete from day one, and they resolve to stubs.

Read `plans/INVARIANTS.md` before writing anything in `sim/`.

## Watching a match

```bash
./run-view.sh                                  # broadcast camera, real-time play
./run-view.sh -- --seed 12 --speed 2 --camera overhead
./run-view.sh -- --shots-out runs/frames --shot-every 90 --auto-quit 20   # headless stills
```

Keys: `space` pause · `.` one tick · `,` one second · `[` `]` speed · `c` camera
(broadcast / overhead / tight) · `r` restart · `s` screenshot · `esc` quit.

Placeholder capsules, deliberately. The ball leaves a fading trail of its last
~2.5 seconds, which is what makes a single still enough to tell a ball that
travels from a ball that pings between bodies — the 3.10 question. `run-view.sh`
falls back to a virtual display when there is no real one, so the screenshot form
works over ssh and in CI.

## Running things

Godot needs writable data directories; `run.sh` sets them inside the project.

```bash
./run.sh --script tools/run_match.gd -- --seed 7            # one match, printed metrics
./run.sh --script tools/run_match.gd -- --seed 7 --out runs/dev/m7.jsonl
./run.sh --script tools/scenario_harness.gd -- --trials 250 # the whole catalogue
./run.sh --script tools/scenario_harness.gd -- --layer 3    # everything item 3 owns
./run.sh --script tools/scenario_harness.gd -- --mechanic KICK
./run.sh --script tools/scenario_harness.gd -- --replay shot_12m_unmarked:1447
./run.sh --script tools/batch_runner.gd -- --tier smoke --config configs/baseline.json --out runs/smoke-1
./run.sh --script tools/report.gd -- --a runs/reference-stub --b runs/smoke-1 --layer 3
./run.sh --script tools/profile.gd -- --ticks 6000          # the perf scenario
./run.sh --script tools/ci.gd                               # everything that gates a commit
```

The agent's two fitted models are regenerated from the sim's own output, not
hand-written. Both are frozen between item boundaries (INVARIANT 9):

```bash
./run.sh --script tools/fit_beliefs.gd -- --all                       # pass / shot belief tables
./run.sh --script tools/batch_runner.gd -- --tier gate --keep-logs --out runs/r   # xT needs the logs
./run.sh --script tools/fit_xt.gd -- --run runs/r --table xt_r        # the value grid
./run.sh --script tools/fit_xt.gd -- --compare sim/ai/tables/xt_seed.json sim/ai/tables/xt_r.json
```

Any tunable can be overridden from the command line while tuning:

```bash
./run.sh --script tools/scenario_harness.gd -- --id shot_12m_unmarked --set "stub.gk_dive_rate=5.5"
```

## Layout

```
sim/core/        world state, tick driver, RNG bank, config, mechanic registry,
                 Reach, Pressure, StrikeWindow, possession query, xG surface
sim/events/      event log + schema
sim/ai/          the agent's fitted models: belief tables, xT value grid, tables/
sim/mechanics/   one directory per mechanic: interface + stub + real
sim/rules/       boundary, offside, fouls, cards, restarts, referee
sim/match/       match runner, decision router, contests, formation, team setup
sim/replay/      recorder, replay player, divergence bisect
view/            the viewer: pitch, capsules, broadcast camera, HUD (reads sim, never writes)
tools/           batch runner, scenario harness, metrics, comparison, report, CI, profiler
scenarios/       the isolation-test catalogue (JSON); pending/ holds specs waiting on items 6+
configs/         run configurations (pinning + tunable overrides)
runs/            immutable run directories
```

## The rules that hold everything up

- The ball is a free physical body. Nothing owns it; nothing sets its position
  outside `sim/mechanics/ball/`. CI greps for both.
- Same seed, same binary → identical match. No global RNG, no wall clock in
  `sim/`; one RNG stream per subsystem.
- Stubs are permanent, pinned per mechanic, with the prerequisite closure
  enforced at load.
- Every attribute has a declared consuming mechanic, checked in both directions.

One thing to know before reading any match statistic: `configs/baseline.json`
sets `compression.conversion_inflation` to 3.0, which is item 9's dial for hitting
the 3.2–3.8 goal target while items 6–7 are unbuilt. Matches therefore convert at
about 2.9× real rates. Scenarios default to 1.0 and keep measuring the honest
model. `plans/TRADE_REGISTER.md` has the magnitudes and the way back.

`plans/STATUS.md` records what is measured, what is in band, and what is not.

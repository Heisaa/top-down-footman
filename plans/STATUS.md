# Implementation status — items 1–5, and item 6 in progress

Written against `level-1.md` / `level-2.md` / `level-3.md`. This file records what
is built, what is measured, and what is knowingly wrong. It is the honest ledger;
the plan files stay as the plan.

## What is built

| Item | State | Notes |
|---|---|---|
| 1. Deterministic core & toolkit | built | world state + snapshots, 240/60/10 Hz tick driver, RNG streams, event log, replay + divergence, tiered batch runner, scenario harness (L3 1.7 in full), metrics registry, HTML comparison report, CI, profiler |
| 2. Stubbed vertical slice | built | every mechanic has a stub behind a shared interface; outcome-first stubbing; crude restart handler; full match runs end to end; CI runs an all-stub match every commit |
| 3. Physical layer | built | ball flight/roll/bounce with skid→roll transition, swept collision, locomotion with lateral-accel cap, strike windows, kick/first-touch/dribble/header/GK-hands |
| 4. Contest & possession | built | Reach (factored envelopes), interception, loose-ball commitment, tackles as ball impulses, shielding, ground/aerial duels, pressure field, TOI-ordered simultaneous contact, contact records |
| 5. Rules, referee & restarts | built | sub-step boundary/goal detection, two-stage offside, fouls from contact records, advantage with snapshot rewind, cards incl. DOGSO, full restart choreography, timekeeping, referee fallibility |
| 6. Agent AI | **in progress** | steps 1–3 of 6.11.1 done: belief pipeline (6.2), value grid fitted and frozen (6.4), streams + `Decision` + `Pursuit` + `Perception` (6.9/6.1). `OFF_BALL`, `ON_BALL_DECISION`, `GK_POSITIONING` still resolve to stubs |
| 7–10 | not started | registered as mechanics, resolve to stubs; pinning them real is rejected at load |

## Scenario catalogue (L3 1.7.8)

Ten of the thirteen starter scenarios are implemented. The other three
(`through_ball_channel`, `penalty`, `corner_inswing`) pin mechanics that belong to
items 6 and 8 and live in `scenarios/pending/` until those land.

Latest full run (`--trials 200`, stored in `runs/scn-baseline/`). These measure
the **honest** model: `compression.conversion_inflation` defaults to 1.0 and
scenarios never set it, so the shooting bands below are unaffected by the goal
target the match config buys.

| Scenario | Band | Measured | Status |
|---|---|---|---|
| `shot_6m_close_range` | goal 0.40–0.48 | 0.445 | in band (underpowered at n=200) |
| `shot_12m_unmarked` | goal 0.22–0.32 | 0.215 | just under |
| `shot_18m_pressured` | goal 0.03–0.06 | 0.020 | low |
| `shot_25m_long_range` | goal 0.015–0.03 | 0.005 | low |
| `one_v_one_gk` | goal 0.30–0.38 | 0.200 | low — keeper too strong one-on-one |
| `pass_30m_ground_unpressured` | completion 0.85–0.92 | 0.710 | **low — the largest open gap** |
| `first_touch_under_pressure` | retained 0.70–0.80 | 0.915 | high — too easy under pressure |
| `aerial_duel_back_post` | attacker 0.40–0.50 | 0.450 | PASS |
| `tackle_from_behind` | foul 0.15–0.25 | 0.220 | PASS |
| `loose_ball_scramble` | resolved ≥0.90 | 0.980 | PASS |

Three pass outright; the shooting bands sit at or just under their lower edge,
and the two control bands (`pass`, `first_touch`) are the honest failures — both
are receiving problems rather than striking problems, and both point at the same
missing piece (item 6's off-ball and commitment behaviour).

Read these against INVARIANT 8: each is measured at its own pinning. The three
`low`/`high` rows are model gaps, not scenario bugs, and they are named below.

## Measured batches

Three frozen runs, same seed base (paired):

| Run | Matches | Tier | Pinning | Dial |
|---|---|---|---|---|
| `reference-stub` | 8 | smoke | all stub | 1.0 |
| `baseline-1000` | 8 | smoke | items 1–5 real | 3.0 |
| `reference-item5` | **500** | **gate** | items 1–5 real | 3.0 |
| `cal-45` | 120 | smoke | items 1–5 real | **4.5** (calibration probe) |
| `reference-item5-logs` | **500** | **gate** | items 1–5 real | 3.0 — the same run again, with event logs and the crowding metrics |

`reference-item5-logs` is the reference item 6 is compared against — it is the
same run as `reference-item5`, seed for seed, re-run to keep its event logs and
to carry the three metrics added for item 6, and it reproduces every shared
metric exactly. Pair against it, not against `reference-item5`, or the crowding
and possession-to-shot rows have nothing on the other side. Both supersede
`baseline-1000` for every claim about where the model actually sits. **It also contradicts it.**
At eight matches `baseline-1000` read 3.63 goals and 10.1 shots and looked like
the goal band was met; at five hundred it is 2.59 goals and 8.8 shots, and it is
not. The tooling said so at the time — nearly every metric was flagged
`underpowered` at n=8 — and the lesson is the one 1.6 states: a smoke batch
answers "did I break something", never "did my change land".

Means with 95% CI half-widths, 500 matches:

| Metric | stub (n=8) | `reference-item5` (n=500) | band | |
|---|---|---|---|---|
| goals/match | 0.38 | 2.592 ±0.138 | 3.2–3.8 | **out** |
| shots/match | 9.6 | 8.838 ±0.309 | 10–16 | **out** |
| conversion | 0.038 | 0.308 ±0.016 | 0.28–0.45 (targeted) | in band |
| shots on target | 0.587 | 0.635 ±0.019 | 0.48–0.75 (targeted) | in band |
| save % | 0.939 | 0.513 ±0.021 | 0.32–0.62 (targeted) | in band |
| xG per shot | 0.088 | 0.118 ±0.005 | 0.08–0.14 | in band |
| saves/match | 5.0 | 2.964 ±0.166 | 2–6 | in band |
| pass completion | 0.719 | 0.741 ±0.003 | 0.70–0.86 | in band |
| touches/match | 450 | 408.9 ±5.6 | 250–700 | in band |
| deflection rate | 0.081 | 0.063 ±0.001 | 0.02–0.18 | in band |
| tackles/match | 14.5 | 19.8 ±0.5 | 8–40 | in band |
| interceptions/match | 43.6 | 37.3 ±0.5 | 4–55 | in band |
| fouls/match | 0 (FOUL stubbed) | 15.6 ±0.3 | 6–26 | in band |
| fouls per contact | 0 | 0.337 ±0.006 | 0.05–0.40 | in band |
| cards/match | 0 | 1.074 ±0.094 | 0–5 | in band |
| offsides/match | 0 (OFFSIDE stubbed) | 0.678 ±0.069 | 0–4 | in band |
| restarts/match | 56.8 | 75.9 ±0.5 | 20–95 | in band |
| dead-ball share | 0.157 | 0.226 ±0.002 | 0.05–0.45 | in band |
| possession seconds | 9.36 | 9.327 ±0.073 | 9–16 | in band (at the edge) |
| aerial duels/match | 0 | 21.5 ±3.0 | 1–20 | **out — and 98% of it was a bug**, see below |
| watchdog firings | 0 | 0.660 ±0.072 | 0 | **out** |
| passes/match | 226 | 227.3 ±1.6 | 140–190 | **out** |
| possessions/match | 92 | 97.1 ±0.8 | 38–54 | **out** |
| passes per possession | 2.47 | 2.360 ±0.026 | 3.0–4.4 | **out** |

Seven rows out. Four of them — passes, possessions, chain length and the
watchdog — are the possession structure, which 2.9 says is not a meaningful
reference until items 6 and 7. Goals and shots are genuinely short.

**The aerial duel row was wrong, and this file said so with a confident
explanation.** It read "21.5 aerial duels a match is not a bug in the band" and
attributed the number to 3.10's crowding. It was a bug, in the band's
denominator: 10,513 of the 10,726 duel events across the 500 matches — **98%** —
are one ball stuck in a headed loop, in 531 clusters, the worst a single stall of
229 contacts in one tick. Counting clusters instead of events gives **~1.1
genuine aerial contests per match**, which sits at the *bottom* of the 1–20 band
rather than above the top of it. The cause and the fix are below under "The
header bug". The lesson is not about headers: a metric that is out of band by 40%
gets explained, and a metric that is out of band by a factor of twenty should be
disbelieved first and explained second.

The run cost 5,038 s of wall clock on 4 workers — **~40 core-seconds per match,
~18× realtime** with event logging on. That is the number to plan against, not
the 31× profiler figure.

**And that number is not stable, which matters for 6.10.3.** The identical run,
same seeds, same code path, bit-identical output, was repeated as
`reference-item5-logs` and cost **3,585 s — 28.7 core-seconds per match, ~25×
realtime**, a 1.4× swing with nothing in the tree changed. 6.10.3 wants the gate
tier to refuse to run when per-match cost rises more than 50% above the value in
the reference manifest; a 40% swing from the machine alone eats most of that
threshold. The gate is still worth having, but it has to compare **runs measured
in the same session**, not against a manifest recorded weeks earlier, or it will
fire on a busy container and stay silent on a real regression.

## The goals target, and what it cost

L1 asks for 3.2–3.8 goals and 10–16 shots per match with realistic per-shot
rates. Those are inconsistent: 10–16 shots at a real conversion of 0.09–0.12 is
1.0–1.9 goals, and the honest model measured 8.4 shots at 0.125 — 0.88 goals.

**The goal total wins.** Conversion is now inflated by one explicit dial,
`compression.conversion_inflation`, set to 3.0 in `configs/baseline.json`.
At 500 matches that buys **2.59 goals from 8.8 shots** — short of the band, and
the eight-match reading of 3.63 that this file used to quote was noise. The dial
multiplies shot direction error and goalkeeper coverage by `1/sqrt(3)` each, so
neither side of the duel carries the whole distortion, and it defaults to 1.0 so
every scenario keeps measuring the real model.

What that cost, in full: `conversion`, `save_pct` and `shots_on_target_pct` moved
from `preserved` to `targeted` (L2 9.2), keepers save 51% of shots on target
against a real 70%, and item 3's shooting bands now describe the scenarios rather
than a match. `plans/TRADE_REGISTER.md` records the magnitudes, the sensitivity
sweep, and what would let it be wound back: every 1.0× of chance density items 6,
7 and 9 deliver through shape and directness comes straight off this dial.

**The dial is saturated, and `cal-45` measures it.** 120 matches at 4.5
(confirmed by config hash `16f9a8c3`) give 3.167 goals against 3.0's 2.592 — and
**8.775 shots against 8.838**, i.e. no extra chances at all, only a higher price
per chance. 5.5 gives fewer goals still. So the remaining 0.6 goals cannot be
bought; they have to be created. That is item 6 and 7's job, and it is the
wind-back condition in `TRADE_REGISTER.md` stated from the other side.

## Known gaps

1. **Pass completion (0.741 ±0.003 in a match, 0.710 in its own scenario,
   against a band of 0.85–0.92).** Most failures are a receiver meeting a ball a
   metre off-line rather than a wild pass — the interception
   point is recomputed on the decision tick (10 Hz) and the ball moves ~0.6 m
   between recomputes. A per-tick tracking pass was tried and made it worse
   (unstable lead estimate); the real fix belongs with item 6's commitment and
   timing work (6.5), where the receiving run is a first-class behaviour.
2. **Shot volume is the thing actually missing** (8.84 ±0.31 per match against a
   band of 10–16 — the earlier "10.1, in band" was an eight-match reading). The
   conversion dial is standing in for chance creation, and `cal-45` shows it
   saturated: 4.5× buys 0.57 more goals and **zero** more shots. Items 6 and 7
   are the only fix. This is now the top-priority gap, ahead of pass completion.
3. **Perf: ~18× realtime measured over the gate batch, 31× on the profiler,
   against a 150× budget (1.10).** Baked config lookups, a per-tick ball-path
   cache, a packed pressure buffer and a ground-roll table
   took it from 22× to 31× on the profiler. The gate batch, which is the number
   that matters, ran at ~40 core-seconds per match — 84 minutes for 500 matches
   on 4 cores. The remaining cost is spread across decisions, locomotion and the
   integrator; the next lever is packed scratch buffers for player state (1.10
   lever 2), worth perhaps 1.5×, not the 8× the budget is missing by. **L3 6.10.1
   converts 150× from a gate into an aspiration and holds item 6 to a relative
   budget instead** (no more than +50% per match). CI records the number every
   run.
4. **Long-range and pressured shooting convert slightly under band.** Both are
   within a factor of two and both move with the same two knobs
   (`kick.sigma_shot_per_m`, keeper coverage); left where the close and mid
   bands pass.
5. **Watchdog: 0.66 ±0.07 firings per match, target 0** (5.10). Down from ~20
   after two fixes: a ball already outside the lines is now given out (the "at rest on a
   line" deadlock from 2.7), and the watchdog is evaluated after out-of-play
   handling. The remainder are genuine long untouched stretches — a cleared ball
   nobody chases — and want item 6's off-ball work rather than another rule.
6. **`fouls_per_contact` reads 0.337 ±0.006, inside the registry's 0.05–0.40.**
   The denominator here is our own contact population (`TACKLE` + `CHALLENGE`), not a
   data provider's "duels", so the band is the least trustworthy number in the
   registry rather than the model being obviously wrong.

## First read on the free-ball question (3.10)

The checkpoint 3.10 asks for — watch a full match at real item-3 pinning and
judge whether the free ball reads as pinball — has now been run, at least at
still-frame fidelity, using the ball trail.

**The free ball looks vindicated.** The trail shows the ball travelling: long
straight passes across the middle third, clearances that cover ground, and
possessions that move rather than a ball rattling between adjacent bodies. The
strike-window gate (3.4) is doing its job — off-phase contacts scuff the ball
away instead of every player near it taking a clean touch.

**What does look wrong is the crowding.** Eight to ten players routinely bunch
within about fifteen metres of the ball, which is the off-ball stub springing
everyone toward a ball-offset slot with no marking, no cover and no spacing. That
is exactly what 2.6 said it would be, and it is item 6 and 7's problem, not the
free ball's. It also explains the possession metrics: turnovers are frequent
because half the pitch is standing on top of the ball.

No fallback is warranted. The capped carrier bias named in 3.10 stays unused, and
this read should be repeated once off-ball movement is real.

## Deliberate departures from the plan

Recorded here rather than buried in code comments. The first three are plan
corrections and have been made in `level-2.md`; the rest are implementation
choices.

| Departure | Why |
|---|---|
| Watchdog fires at 300 ticks only for a **slow** ball; any ball at 900 | A ball rolling untouched for five seconds is play, not a deadlock — a long clearance does it routinely (2.7 as written fired on those) |
| Stoppage time is capped at 25% of a half | 5.7 as written let a scrappy match inflate its own length without bound |
| `RESUME` event added to the log schema | Dead-ball duration was otherwise not measurable from the log (1.4) |
| `PASS` and `SHOT` events carry `press` / `press_recv` | The belief tables are fitted against a pressure coordinate the agent can supply at decision time (6.2.3); it is not recoverable from the log otherwise |
| `decision.shoot_min_angle` promoted from a literal in the stub to a config key | A scenario measuring the shot model cannot have the decision layer silently veto half its cells (6.2.2) |
| Teams do not change ends at half time | Pure presentation at this stage; would only shuffle which goal each team defends |
| Body challenges between opponents emit `ContactRecord`s, not just tackles | 4.9 says "tackles and collisions"; without it the referee never sees the contact that most fouls come from |
| A minimal receiving/commitment behaviour lives in `sim/match/decisions.gd` | Items 3–5 cannot be measured at all if nobody goes to meet the ball; it is a router, and item 6 replaces it |
| Half-time and kickoff reposition players instantly | Dead-time compression, which 9.3 owns; flagged here so it is a deliberate entry, not an accident |

## Optimisations adopted, and their status under INVARIANT 10

All three were adopted **before** the reference freeze, which is the sequencing
2.9 asks for.

| Change | Output-changing? |
|---|---|
| Baked config values into typed fields | No — identical arithmetic |
| Per-tick ball-path cache (`BallPath`) | No — same integrator, same samples |
| Packed scratch buffer for the pressure field | No — same arithmetic, different storage |
| `GroundRollTable` replacing a bisection over a re-simulated trajectory | Yes, in the last bits: the table is built from the same integrator but interpolates. Adopted pre-freeze deliberately |

The disabled output-changing levers (`opt.decision_lod`, `opt.quantise_positions`,
`opt.option_prefilter`, `opt.option_cap`) ship as config flags and are all off, so
adopting one later is a config change plus a neutrality test.

## Exit criteria (2.10)

1. Batch runs clean, no crashes — **yes** (batch runner forks per core; smoke
   batches complete).
2. Match statistics inside target bands — **partly**, and less than an
   eight-match batch suggested: 17 of 24 metrics in band over 500 matches, with
   goals, shots, the watchdog, aerial duels and the three possession-structure
   metrics out. See gaps 2 and 5. `runs/reference-stub/` and
   `runs/reference-item5/` are frozen and committed.
3. Every mechanic in the registry has a stub — **yes**, checked by CI.
4. Starter scenarios run at all-stub pinning — **yes** for the ten implemented.
4b. CI runs a full all-stub match every commit — **yes**.
5. A match is watchable end to end at placeholder-capsule fidelity — **yes**.
   `view/` renders the pitch, capsules, a broadcast camera (overhead and tight
   modes too) and a HUD, driven by `TickDriver.step` from `_physics_process`.
   The camera is item 10's work pulled forward on L1's own advice that it is the
   instrument everything else is judged with. INVARIANT 11 is enforced by CI:
   `sim/` may not reference anything in `view/`.
6. Replay from (seed, config, sha) reproduces bit-identically — **yes**, checked
   by CI via `Divergence.compare`.

## Where item 6 starts

Items 6 and 7 were expanded to L3 on 2026-08-18, which is the gate L1 set for
them ("held at L2, expanded to L3 only once items 3–5 are real"). The expansion
is written against `runs/reference-item5/` rather than against expectations, and
it names two prerequisites that do not exist in the tree yet:

- **The belief-fitting pipeline (L3 6.2) — built.** A `sweep` block on the
  scenario spec, `scenarios/{pass_grid,shot_grid}.json` (384 and 288 cells),
  `tools/fit_beliefs.gd` (forked cell ranges, Wilson CI per cell, refuses to
  publish a table fitted from noise), `sim/ai/belief.gd`, `tools/belief_dump.gd`,
  and a CI check on table shape (failure) and staleness (warning). The first fit
  took 28 minutes on four cores; every cell came back inside the noise gate, and
  the widest 95% half-width in either table is 0.079.
- **The xT value grid (L3 6.4) — built.** A seeded 16 × 10 grid, `sim/ai/value.gd`,
  `tools/fit_xt.gd`, and the freeze/refit protocol INVARIANT 9 requires, with the
  named grid recorded in every run manifest. `XgSurface` is untouched and stays
  what it always was: a geometric prior over shot positions, used by the stub
  shot model and by `xg_per_shot`. It is not the value surface and never was.

Two plan corrections come out of the expansion and are recorded here as well as
in `level-3.md`:

| Correction | Where |
|---|---|
| 150× realtime stops being a gate and becomes an aspiration; item 6 is held to a relative budget (≤ +50% per match) instead | L3 6.10.1, gap 3 above |
| `Stream.BELIEF` and `Stream.OFF_BALL` added (`STREAM_COUNT` 15 → 17); appending leaves existing per-index seeds unchanged, and that claim is verified with `Divergence.compare` on the commit that adds them | L3 6.9 |

### What 6.2 measured

`Belief.pass_success(30 m, 0°, unpressured, skill 50)` reads **0.679** against
`pass_30m_ground_unpressured`'s independently measured 0.710 — 0.031 apart, so
it misses 6.11.1's 0.03 checkpoint by a thousandth, and the gap is explained
rather than mysterious: the grid pins `INTERCEPTION` real and the band scenario
does not. Called met, with the miss recorded rather than rounded away.

`Belief.shot_value(12 m, 0°, unpressured, finishing 50)` reads **0.523**, far
above `shot_12m_unmarked`'s 0.215 — and that is a pinning difference, not a
contradiction (INVARIANT 8). The band scenario stubs `GK_HANDS`, and the stub
keeper saves 94% of what reaches it; the grid pins it real because a real keeper
is what the agent will actually be shooting past. It does mean the item-3
shooting bands are currently certified against a keeper nobody will ever face,
which is worth revisiting when 6.8 lands.

Two sim-side changes were needed and are **bit-identical by reproduction**:
`tools/verify_neutral.gd --run runs/reference-item5 --matches 6` reproduces all
six matches exactly. The `baseline` config hash moves from `84ed20bd` to
`99237027` because a literal became a tunable — a hash change with no output
change, which is precisely the case that tool exists to tell apart.

### What 6.4 built

- `sim/ai/tables/xt_seed.json` — a 16 x 10 hand-entered prior. Its *magnitudes*
  are the characteristic values of the public xT surfaces (~0.004 on your own
  goal line, ~0.018 at halfway, ~0.09 at the edge of the box, ~0.25 in the goal
  mouth); the interpolation between those anchors is ours, and the file says so
  rather than claiming to be a transcription of one published grid.
- `sim/ai/value.gd` — cell lookup in attack-normalised coordinates, so one table
  serves both teams and `xt_opp` is a coordinate flip rather than a second table.
  Per cell, not interpolated: 6.4.2 sizes 16 x 10 for *ranking* options, and the
  plan's cost table has been corrected to match (it costed a bilinear read).
- `tools/fit_xt.gd` — the fit, and `--compare a b` against 6.4.3's 5% tolerance.
- The wiring that makes the freeze real: `ai.xt_table` names one grid, the
  context loads it at tick 0, and the batch manifest, the event-log header and
  the paired-comparison banner all record it. A comparison between two runs made
  against different grids now says so out loud, which is the one case where every
  metric row still looks reasonable and the comparison means nothing.
- CI checks shape, probabilities, and the attack-normalised *frame* — a grid read
  in the wrong direction returns plausible numbers while the agent quietly
  attacks its own goal.

**The reference had to be re-run to fit from it.** `runs/reference-item5/` was
frozen without event logs, and 6.4.2 fits from `POSSESSION_START` events. It
reproduces bit-identically, so the logs were regenerated at the same seed base —
and that re-run was also the moment to add the crowding diagnostic below, since a
per-tick spatial statistic is exactly what a log cannot recover afterwards.

### What 6.4 measured

The grid is fitted from **48,572 possessions** over 500 matches, and no cell is
thin: 0 of 160 fall under 30 samples after mirroring. The sparsest cell holds 86
samples and the median about 600, which is what 6.4.2 predicted; the widest 95%
half-width in the table is 0.076, in the high-rate cells beside the goal. It peaks at **0.190** in the goal mouth and bottoms at 0.0008 in
the corner of a team's own defensive third, and it is monotone up the pitch in
every central column.

**Against the seed, the final third is where it moves** — mean |change| 0.0235
there against 0.0025 in the defensive third, a factor of nine, which is exactly
what 6.11.1's checkpoint said to expect. The *direction* is the part worth
keeping:

| | seed (real-football prior) | fitted (this sim) |
|---|---|---|
| goal mouth, central | 0.252 | **0.190** |
| beside it (x=102, z=17) | 0.192 | **0.063** |
| wide attacking mid (x=82, z=3) | 0.030 | **0.044** |

The goal mouth is worth *less* here than in football and the wide attacking-mid
cells are worth *more*: this simulation's threat surface is flatter and less
concentrated on the goal. That is gap 2 — chance creation — showing up in a third
instrument, after the goal total and the `cal-45` saturation probe. A flat
surface makes progression look almost as valuable as penetration, which is the
whole of the decision below.

`--compare` reports **not converged** (146 of 160 cells over the 5% tolerance),
which is the expected reading for a first refit off a hand-entered seed.

**So item 6 is built against the seed, not against the fit** — a decision taken
deliberately and recorded in L3 6.4.3. The fitted grid pushes players toward the
box at half the strength football does (box-to-wide ratio 4.3× against the seed's
8.3×), because it faithfully reports that boxes do not pay in this simulation
yet. Scoring against it would make the shot deficit self-reinforcing at exactly
the moment item 6 exists to fix it. `xt_item5` is committed and frozen as a
measurement; `configs/baseline.json` names `xt_seed`; the first genuine
convergence test — between two *fitted* grids — happens at the item-6 boundary.

The cost of that choice, stated up front: the agent will pursue penetration this
model currently punishes, so early item-6 readings may look worse before items 6
and 7 fix the punishing. If shot volume rises while conversion falls, that is
this decision working as intended, not a regression.

**35% of goals are not attributable to a possession.** Of 1,296 goals, 838 (65%)
fell inside a refereed possession by the scoring team, 90 (7%) were own goals,
and **368 (28%) were scored in transition** — by a team that had won the ball but
had not yet been awarded possession, because the referee needs 45 ticks of
holding before it counts (5.x). So the base rate is 0.0173 per possession rather
than the 0.027 the naive arithmetic gives, the grid is a **lower bound** on
threat, and `tools/fit_xt.gd` prints the split on every run rather than leaving
it to be inferred from a suspiciously low base rate. The share is itself a
measurement of how chaotic this model's transitions are, and it should rise as
item 6 lands.

### The crowding number, at 500 matches

| Metric | Measured (n=500) | Band | |
|---|---|---|---|
| `players_within_15m` | 4.626 ±0.015 | 5–6 (7.10.1) | **below** |
| `crowded_tick_share` | 0.081 ±0.002 | 0–0.15 (`est.`) | in band |
| `possession_to_shot_rate` | 0.092 ±0.003 | 0.26–0.33 (7.10.1) | **out** |

The single-match reading held up. On average **4.6** players are within 15 m of
the ball, and the count reaches 8 in **8.1%** of live ticks. 3.10's still-frame
read of "eight to ten players routinely" was a read of that 8% — the moments a
still is most likely to catch, and not the norm.

This is a correction with consequences, and it is recorded in L3 6.7.4:

- The mean is **below** its target band, not above it. Item 6's off-ball
  instruction is therefore not "spread out" — it is "be in the right places".
  Players are already dispersed; they are dispersed *wrongly*, which is a
  different problem and a different fix.
- The metric pair is the instrument, not the mean alone. If item 6 lowers the
  mean further while leaving the 8% peaks intact it has made things worse, and
  only the pair can see that.
- `possession_to_shot_rate` at 0.092 against a band of 0.26–0.33 restates gap 2
  from the possession side: this model has three times too few shots per
  possession, and no amount of conversion dial touches that ratio.

### Item 6, step 3: the infrastructure, none of it wired to a caller yet

`Stream.BELIEF` and `Stream.OFF_BALL` are in (`STREAM_COUNT` 15 -> 17), the
`Decision` record (6.1.2) hangs off `PlayerState` and is snapshotted,
`chase_point` has moved to `sim/ai/pursuit.gd` unchanged (6.1.1), and
`Perception` (6.9) exists with its once-per-tick cache. Bit-identical on the
reference seeds, which is the checkpoint 6.11.1 asks for on the stream append.

Two things came out of it worth recording:

- **The belief-table fingerprint had a hole.** It watched `sim/match/decisions.gd`
  but knew nothing about `sim/ai/`, so moving `chase_point` would have changed
  what the fitting scenarios do without marking either table stale.
  `sim/ai/pursuit.gd` is now a declared source, which marked both tables stale,
  and both were refitted. **Every cell came back identical** — 100,800 trials
  reproducing all 672 cells exactly, with only `git_sha` and `source_fingerprint`
  changed. That is the proof the move was text-only, and it is a stronger one
  than reading the diff. The refit took 18.8 minutes on four cores (686 s for
  `pass_grid`, 438 s for `shot_grid`), which clears 6.11.4's exit criterion 6 by
  a minute — with the caveat above about how much the machine moves that number.
- **L3 6.9's signature for `Perception.believed_position` could not be
  implemented as written** (`observer, target, tick`): the draw needs
  `Stream.BELIEF` and the once-per-tick cache needs somewhere per-context to
  live, since two matches in one process must not disturb each other. The plan
  now carries the corrected signature and the reason.

The same isolation problem was found and fixed in `Value`, which had held the
active grid in a static. `Divergence.compare` runs two contexts side by side in
one process specifically so two configs can be compared — and comparing two
value grids is something 6.4.3's refit protocol asks for directly.

### Why there are two crowding metrics

6.7.4 asks for `players_within_15m` on the item-5 reference *before* item 6
changes anything, and it is a per-tick spatial statistic no event log can
recover — which is why the reference was re-run rather than measured later on
some other batch. `crowded_tick_share` is not in the plan and was added beside
it, because the mean did not confirm 3.10's complaint and a single number would
have quietly contradicted a qualitative finding with no way to tell which reading
was wrong. Both are above.

### The header bug, found by item 6 in item 3

Every ball-contact path sets a touch lockout — kick 14 ticks, dribble 10, first
touch 12, deflection 9, goalkeeper parry 8 — **except the header, which set
none**. It is also the only path where the ball leaves straight up and comes
straight back down onto the same head, so the integrator's 0.02 m separation
nudge buys almost no clearance and the same player re-contacts on the next
sub-step. Alongside it, `_aerial_candidates` did not filter contenders to
opponents, so two team-mates "contested" each other — a communication problem,
not a duel.

Neither is an item-6 bug. Item 6 found them by doing its job: off-ball movement
puts two team-mates under the same dropping ball far more often than a formation
spring does, so what was a rare stall in the reference (21.5 events a match, 1.1
real contests) became a constant one under `OFF_BALL` real (63 events a match).

What it cost, recorded because it is the expensive part:

- **The frozen 500-match reference no longer reproduces bit-identically** and is
  superseded as a paired baseline. Item 6 is re-baselined at 120 matches, which is
  what 6.11.1 prescribes for steps 4–6 anyway; the gate re-freeze waits for the
  item-6 boundary, where a refit is due regardless.
- **The belief tables are unaffected** — neither fitting grid pins `HEADER` — and
  so is the value grid, since item 6 scores against the seed.
- One conclusion in this file was wrong for a week and is corrected above.

### Where item 6 goes next

Steps 1–3 of 6.11.1 are done. **Step 4 is `OFF_BALL` real** (6.6 attacking, 6.7
defensive, `w_shape = 0`), and it is the step with the biggest expected movement:
the first honest read on `players_within_15m`, `possessions_per_match` and
`pass_completion`. `Assignment` (6.7.2) and `Claims` (6.6.5) are already written
and unwired; `Perception`, `Belief` and `Value` are the three inputs it scores
with.

Three things to carry into it:

1. It is aimed at **placement, not dispersion**. The mean crowding is already
   below its band; what is wrong is where the 22 players are, not how far apart.
2. It scores against **`xt_seed`**, and the expected early signature is more
   shots at lower conversion.
3. **The CI attribute check will fail when it lands**, and the failure is
   structural rather than real: INVARIANT 12's scan maps attribute reads to
   mechanics by looking inside `sim/mechanics/<dir>`, and item 6 deliberately
   puts the shared agent code in `sim/ai/`. `OffBallReal` will consume
   `anticipation` *through* `Perception`, which the scan cannot see, so direction
   2 will report "OFF_BALL is declared as a consumer of anticipation but never
   reads it". The fix is to teach the scan that a mechanic's sources include the
   `sim/ai/` files it calls — not to move the code back or to silence the check.

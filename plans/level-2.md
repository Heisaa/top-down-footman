# 3D Football Match Simulation — Level 2 Plan

## 1. Deterministic sim core & validation toolkit

Proposed layout (greenfield, so these are proposals not discoveries):

```
sim/core/     world_state.gd  tick_driver.gd  rng_bank.gd  sim_config.gd
sim/events/   event_log.gd    event_types.gd
sim/replay/   recorder.gd     replay_player.gd  divergence.gd
tools/        batch_runner.gd scenario_harness.gd  metrics.gd  report.gd
scenarios/    *.json
```

### 1.1 World state data model

The single mutable struct the whole sim reads and writes. No Nodes, no signals, no references to Godot scene objects.

```gdscript
class_name WorldState
var tick: int                     # base ticks since kickoff
var ball: BallState
var players: Array[PlayerState]   # fixed 22; 0-10 home, 11-21 away, index 0/11 = GK
var play_state: int               # enum: LIVE, DEAD, RESTART_SETUP
var restart: RestartState
var score: Vector2i
func snapshot() -> PackedByteArray
static func from_snapshot(buf: PackedByteArray) -> WorldState
```

`BallState` carries `position`, `velocity`, `spin`, `last_toucher: int`, `last_touch_tick: int`. It deliberately has **no owner/carrier field** — that rule is enforced here by absence, so no later layer can quietly add one without editing this file.

Fixed-size arrays indexed by player id, never dictionaries keyed by object. Player identity is an int everywhere in the sim; names and models live in the presentation layer.

**Attribute registry.** `PlayerState` holds the attribute block, so the registry that declares what each attribute *does* lives here too — item 1 owns it, items 3, 4 and 6 consume it. Without a single owner, attributes drift into three states nobody notices: declared but unused, duplicated under two names, or silently read by a mechanic that never declared it.

```gdscript
class_name Attributes
enum A { TOP_SPEED, ACCELERATION, AGILITY, STAMINA, STRENGTH, JUMPING,
         FIRST_TOUCH, CLOSE_CONTROL, SHORT_PASSING, LONG_PASSING, CROSSING,
         FINISHING, LONG_SHOTS, HEADING, CURVE, WEAK_FOOT,
         TACKLING, MARKING,
         COMPOSURE, DECISIONS, ANTICIPATION, OFF_BALL, WORK_RATE, AGGRESSION,
         REFLEXES, HANDLING, REACH, GK_POSITIONING, DISTRIBUTION, COMMAND_OF_AREA }

const CONSUMERS := {
  A.FINISHING:   [Mechanic.KICK, Mechanic.SET_PIECE_PEN],
  A.ANTICIPATION:[Mechanic.INTERCEPTION, Mechanic.OFF_BALL, Mechanic.GK_POSITIONING],
  # ...
}
```

Two CI checks, both cheap and both catching a class of error that is otherwise invisible: **every attribute has at least one consumer**, and **every mechanic reading an attribute is listed as its consumer**. An attribute with no consumer is deleted, not kept "for later" — L1's no-fudge-multiplier rule only holds if this stays enforced.

### 1.2 Fixed-tick loop & multi-rate scheduling

Three rates, all derived from one base tick, all advanced by an explicit loop that never reads engine `delta`:

| Rate | Hz | Work |
|---|---|---|
| Ball sub-step | 240 | Ball integration + swept collision |
| Base tick | 60 | Locomotion, contact resolution, rules |
| Decision tick | 10 | Agent decisions, staggered by `player_id % 6` |

Staggering is deterministic because the phase assignment is a pure function of player index — no round-robin counters, no "whoever is ready".

```gdscript
class_name TickDriver
func step(s: WorldState) -> void            # exactly one base tick
func run_match(cfg: SimConfig) -> MatchResult
```

**Clock note:** the sim runs in real seconds. 12 real minutes = 720 sim-seconds = 43,200 base ticks. The 90-minute game clock is a ×7.5 display multiplier only and must not appear in any physics or decision code — otherwise the 7.5× leaks into the simulation and speeds the play up, which is exactly what we don't want.

In-editor, `step()` is called from a driver Node's `_physics_process`; headless, it's called in a tight `while` loop. Same function, different caller.

### 1.3 Determinism & RNG hygiene

```gdscript
class_name RngBank
enum Stream { LOCOMOTION, KICK_ERROR, FIRST_TOUCH, DUEL, GK, REFEREE, DECISION, SCENARIO }
func _init(match_seed: int)
func stream(s: Stream) -> RandomNumberGenerator
```

One independent generator per subsystem, each seeded from `hash(match_seed, stream_id)`. This matters more than it looks: with a single shared stream, adding one die roll to the kick model shifts every subsequent duel and referee roll, and your A/B comparison becomes noise. Separate streams mean an unrelated change leaves other subsystems bit-identical.

Rules the codebase commits to:
- Never call global `randf()`/`randi()`. A lint script greps for it in CI.
- No iteration over unordered collections; ordered arrays only.
- No engine `delta`, `Time`, `OS`, or frame counts inside `sim/`.
- Determinism is scoped to same-binary-same-platform. `Vector3` is float32 in stock Godot builds, so cross-platform bit-identity is not promised and not tested for.

Streams are half of the comparison methodology; paired seeds (1.6) are the other half. Streams make *untouched subsystems* identical across a change; pairing makes the *touched* one comparable by starting both runs from identical conditions and identical draws.

**Honest limit:** the two compound best for small changes. Tweak a shot-power coefficient and matches stay closely aligned for a long time, so per-match differences are almost pure signal. Change ball drag and trajectories diverge within seconds — the draws are still identical, but the *states* they act on are not, so correlation decays as the match runs and the effective gain shrinks well below 10×. Early-match events stay comparable longest. For large physical changes, lean on `scenario` trials (where the world is small and the divergence window is short) rather than expecting paired full matches to stay sensitive.

### 1.4 Event log schema

One append-only JSONL stream per match — the substrate every metric is computed from, so it gets designed once, early, and versioned.

```gdscript
{ "t": 4821, "type": "SHOT", "player": 9, "team": 0,
  "pos": [88.2, 0.2, 31.4], "data": { "xg": 0.14, "on_target": true } }
```

Initial types: `KICKOFF, TOUCH, PASS, SHOT, GOAL, SAVE, TACKLE, INTERCEPTION, DUEL_AERIAL, DUEL_GROUND, FOUL, CARD, OFFSIDE, OUT_OF_PLAY, RESTART, SUB, PHASE_CHANGE`, plus three added during implementation: `RESUME` (so dead-ball duration is measurable from the log at all), `CHALLENGE` (the contact records a referee judges, which is the denominator of the fouls-per-contact metric) and `WATCHDOG`. `TOUCH` fires on every ball contact including deflections — with a free ball, unintended contacts are a real signal and you want them counted.

Adding an event type is additive; changing one bumps `schema_version` in the match header.

### 1.5 Replay record & playback

Because the sim is deterministic and takes no input, a replay is just `(seed, config, git_sha)` — a few hundred bytes. Playback re-runs the sim.

Plus periodic full snapshots (every 60 ticks) so the viewer can scrub without replaying from kickoff, and so a divergence hunt can bisect.

```gdscript
class_name Divergence
static func compare(a: SimConfig, b: SimConfig) -> DivergenceReport  # first differing tick + field
```

`Divergence.compare` is the tool that answers "what did my change actually do?" — run the same seed before and after, get the exact tick and field where the two worlds first differ.

### 1.6 Tiered batch runner

```
godot --headless --script tools/batch_runner.gd -- --tier gate --seed-base 1000 \
      --config configs/baseline.json --out runs/2026-08-17-baseline/
```

Forks one OS process per core (GDScript has no useful threading for this), each running a seed range, writing one JSONL per match plus a run manifest recording git sha, config hash, seed base and tier. Runs are immutable directories — comparison is always between two named runs, never against a remembered number.

Four tiers, chosen by what they can resolve rather than by how long they take:

| Tier | Size | Wall clock (8 cores) | Resolves | Run when |
|---|---|---|---|---|
| `scenario` | 500–2,000 trials | 2–15 s | Layer-local rates (conversion %, pass completion) to ±1–2 pp | Every coefficient edit |
| `smoke` | 30 matches | ~55 s | Only gross breakage: goals ±0.7, deadlocks, out-of-band rates | Before every commit |
| `gate` | 500 matches | ~13 min | Goals ±0.16, shots ±0.36, most per-match counts | Pre-merge, per layer sign-off |
| `reference` | 5,000 matches | ~2 h | Goals ±0.05, rare events (penalties, red cards, own goals) | Nightly, and before declaring a layer done |

**`smoke` is not a measurement.** With 30 matches the standard error on goals per match is ~0.33, so it cannot distinguish 3.4 from 3.6. It answers "did I break something", never "did my change land". The report (1.9) greys out any metric a tier lacks the power to resolve, so the number is not there to be misread.

**Paired seeds by default.** Comparison runs reuse the seed base, so the report computes the mean of per-match differences rather than the difference of means. Common random numbers cancel most of the match-to-match variance and typically buy ~10× resolving power at the same batch size — often letting `smoke` catch what would otherwise need `gate`. Requires the RNG stream separation from 1.3 to actually pay off.

Interactive tuning lives almost entirely in `scenario`; full matches are for confirming nothing outside the tuned layer moved.

**The neutrality test.** A named procedure for "does this change actually matter?", used for optimisations and refactors: run a paired `gate` batch before and after on identical seeds; if no `preserved` metric moves outside its paired confidence interval, the change is neutral and needs no re-baseline.

This replaces asking whether a change *technically* alters output — nearly everything does, at the last bit. What matters is whether it moves beyond the noise floor, and that is measurable rather than a judgement call. A 13-minute batch is a cheap price for turning an irreversible decision into a reversible one.

### 1.7 Scenario harness `[expanded: L3]`

The real unit-test layer, and the thing that makes a change's effect legible.

```gdscript
class_name Scenario
var id: String
var setup: Callable       # (WorldState, RandomNumberGenerator) -> void
var terminate: Callable   # (WorldState) -> bool
var trials: int
var bands: Dictionary     # metric_id -> [lo, hi]
```

Scenarios are JSON in `scenarios/`, each placing a subset of players and the ball, running to a termination predicate, over K trials. Starter set: `shot_12m_unmarked`, `shot_18m_pressured`, `one_v_one_gk`, `aerial_duel_back_post`, `through_ball_channel`, `pass_30m_ground`, `tackle_from_behind`, `loose_ball_scramble`, `corner_inswing`, `goal_kick_restart`.

Unplaced players are simply absent — the harness works on partial worlds, which is what isolates a layer from everything upstream of it.

### 1.8 Metrics registry & target bands

```gdscript
class_name Metric
var id: String
var owner_layer: int      # which L1 item owns this number
var compute: Callable     # (Array[Event]) -> float
var band: Vector2         # acceptable [lo, hi]
```

Every metric declares its owning layer. The tooling then enforces the discipline from the L1 plan: when you tune layer 7, the report highlights any *layer 3* metric that moved as a **violation**, not a result. That single rule is what converts "did my change work?" from a judgement call into a diff.

Bands are stored per-layer with a source note (real-world reference vs. deliberately compressed target), since the two are tuned against different authorities.

Each metric also declares its per-match standard deviation (measured once from a `reference` run, then stored). That lets the tooling compute resolving power for any batch size and refuse to report a delta the batch cannot support — the guard against tuning on noise.

### 1.9 Comparison report

`tools/report.gd` takes two run directories and emits a static HTML page: every metric side by side, delta, band status, owner layer, and a flag on out-of-band or cross-layer movement. Distributions as histograms rather than means alone — a mean shots-per-match of 13 hides the difference between "every match has 13" and "half have 4 and half have 22".

Static HTML so runs can be committed, diffed, and looked at months later.

### 1.10 Performance budget & optimisation levers

GDScript is a settled decision, so this is a standing budget tracked over the life of the project, not a one-off go/no-go. A `perf` scenario runs in CI and records ticks/second per commit; a regression is a bug like any other.

- **Budget:** 720 sim-seconds in ≤4.8 s wall clock = **150× realtime** per process. That's 43,200 base ticks at ~111 µs each. The target is deliberately above what a `gate` batch needs — item 6 is the known cost bomb, and slack reserved here is what buys the option of never adopting an output-changing lever later. Each tick covers 22 locomotion updates, 4 ball sub-steps with broadphase-culled swept tests, and ~4 staggered decisions. Note that 1.6's batch wall-clocks are *expected* timings at a realistic ~250 µs/tick, not this budget — hitting 150× would roughly halve them.
- **Expectation:** trivially met through item 2 (stubs are dice rolls). The real test arrives with item 6, when decision scoring starts to dominate. Track from the start anyway so the regression is attributable to a commit.
- **If the budget is missed,** the response is optimisation, and `gate` runs get slower until it's done. Levers roughly in order of payoff:
  1. Static typing on every hot variable and function signature — avoids Variant dispatch, the single largest GDScript win.
  2. `PackedFloat32Array` scratch buffers instead of arrays of `Vector3`; no allocation inside the tick.
  3. Uniform spatial grid over the pitch for broadphase, replacing 22×22 pair checks.
  4. Inline hot math; no `Callable` anywhere on the per-tick path (scenario `Callable`s stay at setup/teardown only).
  5. Decision LOD — agents far from the ball evaluate at 5 Hz instead of 10 Hz. **Must be a pure function of world state**, or determinism dies. Note it slightly couples layers: a ball-physics change can shift who is in high LOD, which shows up as decision-layer divergence.
  6. Cache per-tick derived data (pressure maps, nearest-opponent) once rather than recomputing per agent.

`sim/` still stays free of Godot types beyond `Vector3` — now justified by testability and determinism rather than portability.

## Open questions raised at this level

- Snapshot format: hand-rolled `PackedByteArray` (fast, fiddly) or `var_to_bytes` (easy, slower and version-fragile)? Affects 1.1 and 1.5.
- Does the scenario harness need a visual runner in-editor from day one, or is JSONL plus the HTML report enough until item 10?
- Config surface: one big JSON of tunables, or typed `Resource` files per layer? The latter is nicer in-editor but harder to hash for run manifests.

---

## 2. Stubbed full-match vertical slice

Files: `sim/mechanics/*/`, `sim/match/match_runner.gd`, `sim/rules/referee_crude.gd`, `configs/stub_baseline.json`

### 2.1 What is real at tick zero

The free-ball rule (L1) forces the line in a specific place. A stub may apply an impulse; it may never set ball position. So:

| Real from day one | Stubbed |
|---|---|
| Ball physics, integration, collision | Kick quality and error |
| Pitch geometry, lines, goals | First touch quality |
| Locomotion (simple accel/max-speed) | Dribble control |
| Out-of-play and goal detection | All duel resolution |
| Restart choreography | GK handling |
| Match clock, halves, event log | All decision-making and off-ball movement |

Restated: **physics and the laws are real; judgement and execution quality are faked.** This is a narrower stub layer than L1 originally implied, and it's not optional — a probabilistic pass outcome cannot be expressed without either teleporting the ball or synthesising an impulse, and the first is forbidden.

`BALL_PHYSICS` and `LOCOMOTION` therefore have no meaningful stub implementations. They are the *core* of 1.7.8 for the same reason.

### 2.2 The outcome-first stub pattern

Every stub follows one shape: **sample the outcome from a calibrated distribution, then solve for an impulse that realises it.**

```gdscript
# KickResolver interface, shared by stub and physical
func resolve(s: WorldState, kicker: int, intent: KickIntent, rng: RandomNumberGenerator) -> KickImpulse
```

The stub samples where the ball *ends up* and works backwards to launch velocity via a ballistic solve; the physical implementation derives the impulse forwards from body orientation, contact point, and pressure. Same interface, same event emissions, same downstream code — and because the stub emits a genuine impulse into a free ball, deflections, rebounds and unlucky bounces are all live from week one.

Two properties this buys:

1. **Calibration by construction.** The stub hits its target rate because the rate is the input, not an emergent result. That makes it a trustworthy reference (2.9).
2. **Swap-in is total.** Nothing downstream of a mechanic can tell which implementation ran, so replacing one changes exactly one thing.

Cost to be aware of: the ballistic solve is genuinely more code than `if rng.randf() < 0.35: goal()`. Roughly a day per mechanic rather than an hour.

### 2.3 Stub kick and shot

`kick_stub.gd`. Given a `KickIntent` (target point, desired ground/lofted, urgency):

- **Pass:** sample a landing point from a 2-D Gaussian around the target, σ scaled by distance and a flat nominal skill. Ballistic solve for the impulse. No body orientation, no windup, no pressure term.
- **Shot:** sample an aim point across the goal mouth plus surround, from a distribution shaped so that conversion from a given zone matches a reference xG surface. Solve, apply. Off-target shots are genuinely off-target and fly out for goal kicks — no separate "miss" branch.

The xG surface is a coarse lookup over distance and angle. It's the single most load-bearing number in the stub layer, since it sets the goal total that everything else is later measured against.

### 2.4 Stub reception, dribble and touch cadence

- **First touch:** on contact within a control radius, damp ball velocity by a fixed factor and redirect toward the receiver's facing. No skill, no directional error.
- **Dribble:** fixed cadence — a push touch every 24 ticks at a fixed distance ahead. The carrier accelerates onto it via real locomotion.

Even stubbed, the ball is loose between touches and can be intercepted mid-cadence. Possession turnover is emergent from week one, which means the possession-loss rate is real behaviour rather than a tuned probability — worth knowing when reading early numbers.

### 2.5 Stub contests and goalkeeper

- **Ground duel / tackle:** on proximity plus intent, weighted coin flip; the winner receives an impulse toward them, the loser's momentum is unaffected. No physical contact model.
- **Aerial duel:** highest sampled score gets a header impulse; others miss cleanly.
- **Interception:** if a player's capsule intersects the trajectory and a reachability check passes, coin flip on whether they make contact.
- **GK hands:** sample save probability from a distance-and-angle surface; on save, apply a stopping or parrying impulse. Parries are chosen ~25% of the time so rebounds exist in the reference distribution rather than appearing later as a shock.

### 2.6 Stub off-ball movement and on-ball decision

- **Off-ball:** each player springs toward a formation slot offset by ball position — critically damped, no marking, no runs, no pressing.
- **On-ball:** greedy scoring over a small option set. Shoot if inside a distance threshold; otherwise pass to the furthest-forward teammate passing a crude lane check; otherwise dribble forward.

This is the least realistic part of the slice and the most obviously wrong to watch. Accept that — it's replaced wholesale in items 6 and 7, and its only job here is to keep the ball moving so the terminal mechanics get exercised.

### 2.7 Crude referee and total restart handling

The anti-deadlock work, and the item most likely to consume unplanned time.

Handled: goal, throw-in, goal kick, corner, kickoff, half-time, full-time. Deferred to item 5: offside, fouls, cards, advantage.

Deadlock cases that must each have an explicit resolution:
- Ball at rest exactly on a line, or on the goal line without crossing.
- Ball at rest with no active player closest to it (inert players excluded from the query).
- Restart taker unable to reach the ball; ball moved during restart setup.
- GK in possession with no pass option under the greedy decision stub.
- Ball trapped between two players with opposing impulses each tick.

Plus a **global watchdog**: no `TOUCH` event for 300 ticks *while the ball is slow* (under ~1.5 m/s), or 900 ticks regardless of speed → force a dropped ball at the ball's position, emit a `WATCHDOG` event. The event exists so watchdog firings are counted, not silently absorbed — a rising watchdog rate is a regression signal in its own right.

*Corrected during implementation:* the original rule fired on any five-second gap, which a long clearance produces routinely — a ball rolling untouched across the pitch is play, not a deadlock. The watchdog is also evaluated **after** out-of-play handling in the same tick, so a ball that has just left play is never also counted as stuck.

### 2.8 Match assembly

```gdscript
class_name MatchRunner
func run(cfg: SimConfig, seed: int) -> MatchResult
```

Kickoff → 21,600 ticks → half-time reset → 21,600 ticks → full time. Game clock is a ×7.5 display value derived from `tick`, never read by sim code (1.2). Emits one JSONL event stream and a match header with config hash, git sha, seed, and schema version.

Success at this sub-item is narrow and concrete: 500 matches complete with zero watchdog-forced abandonments and zero crashes.

### 2.9 Calibration pass — establishing the reference distribution

The step that makes the whole method work, and the one easiest to skip.

Tune the stub probabilities until a `gate` batch lands on the target match statistics: ~3.2–3.8 goals, ~10–16 shots, plausible save and turnover rates. Freeze that run as `runs/reference-stub/`.

From then on, replacing any mechanic has a precise null hypothesis: **aggregate statistics should not move outside their bands.** Not "the new model looks reasonable" — a paired comparison against a stored reference, per 1.6.

Honest limits on what the stub reference is good for:

- **Valid references:** goals, shots, conversion by zone, save rate, turnover rate, restart counts — anything terminal or mechanic-local.
- **Not valid:** possession share, pass counts, field tilt, chain length. The greedy decision stub produces a possession structure with no relation to football, so those metrics only become meaningful references after item 7. Comparing them against `reference-stub` will produce alarming deltas that mean nothing.

Record which metrics are reference-valid in the 1.8 registry so the report can grey out the rest rather than inviting misreading.

**Re-baselining policy.** `reference-stub` is not the reference forever. Cut a new frozen reference at each item boundary — `reference-item3`, `reference-item4` — keeping the whole chain in git. Comparisons are always against the *immediately preceding* reference, never against `reference-stub` once mechanics have gone real. The chain is also the project's history: diffing `reference-item3` against `reference-item6` shows exactly what the agent layer did to the match.

**Before freezing, make sure the output-changing performance levers (6.10) exist as disabled config flags**, even if none are enabled. Adopting one later is then a config change plus a neutrality test (1.6) rather than a refactor of a loop that never anticipated it. Enabling a lever after this point is allowed — it just has to pass neutrality, or trigger a deliberate re-baseline.

### 2.10 Exit criteria

1. 500-match `gate` batch runs clean, no crashes, no watchdog abandonments.
2. Match statistics inside target bands; `runs/reference-stub/` frozen and committed.
3. Every mechanic in the 1.7.7 registry has a stub implementation behind its interface.
4. All starter scenarios from 1.7.8 run and pass at all-stub pinning.
4b. **CI runs one full all-stub match on every commit, for the life of the project.** Scenarios alone do not exercise the stub layer end to end, and an unexercised stub rots — at which point layer isolation quietly stops working and nobody notices until a confusing result months later.
5. A match is watchable end to end at placeholder-capsule fidelity — ugly and tactically nonsensical, but never confusing about what just happened.
6. Replay from `(seed, config, sha)` reproduces a match bit-identically.

Item 3 does not begin until 2 and 5 hold, since without them there is nothing trustworthy to measure a physical model against.

---

## 3. Physical layer

Files: `sim/mechanics/{ball,locomotion,kick,first_touch,dribble,header,gk_hands}/`

### 3.1 Ball flight and roll

Real constants, not tuned ones — this is the one place where reality is directly available and there's no reason to invent numbers.

Mass 0.43 kg, radius 0.11 m, frontal area 0.038 m². Drag `F = ½ρC_dAv²` with ρ=1.225 and C_d≈0.25, which is ~5.2 N at 30 m/s — a 12 m/s² deceleration, far too large to omit. Magnus lift from the spin vector with C_l≈0.25, giving bend on struck balls without a special-case "curve" mode.

Rolling resistance on grass C_rr≈0.10 (~1 m/s² decel). The detail that matters for pass feel: a driven pass leaves the foot **skidding**, not rolling, and transitions to rolling when `v = ωr`. Skidding decelerates faster and the transition is visible. Modelling it is a handful of lines and it's most of why a firm pass looks right.

Bounce: normal restitution ≈0.6 on grass, tangential friction converting horizontal speed into spin on impact — so a backspun ball checks up, for free, with no special case.

*Band: firm ground pass covers 30 m in ~1.4 s; lofted clearance hangs ~2.5 s.*

### 3.2 Collision and sub-stepping

Swept sphere against upright capsules at 240 Hz (1.2). At 30 m/s the ball moves 12.5 cm per sub-step — comfortably under its own radius, so no tunnelling.

Body contact is always live and never filtered by intent: a ball striking an unaware player deflects. Broadphase is the uniform grid from 1.10, since 22 capsule tests per sub-step at 240 Hz is ~21k tests/second/match and the naive version will show up in the budget.

Deflection off a body uses lower restitution (≈0.4) and imparts spin. Deflections must emit `TOUCH` events with a `deliberate: false` flag — they're a real share of chance creation and you want them counted, not invisible.

### 3.3 Locomotion

Speed-dependent acceleration `a = a_max(1 − v/v_max)`, with a_max ≈ 4.0 m/s² and v_max from the `top_speed` attribute over roughly 7.5–9.5 m/s. Deceleration ≈6 m/s².

Turning is the constraint that shapes everything downstream: lateral acceleration caps at ~5 m/s², so at 8 m/s the tightest arc is `v²/a` ≈ 12.8 m. Players must slow to turn sharply — that single limit is what makes chases, overlaps and defensive recovery look like football rather than like RTS units. Backpedal caps at ~60% of v_max, lateral shuffle ~70%.

*Band: 0–30 m split matches real players (~4.0–4.3 s).*

### 3.4 Strike windows — the anti-pinball mechanism

The most important sub-item in item 3, and the one with no equivalent in a glued-ball design.

If any player may strike the ball on any tick the ball is within reach, 22 agents around a free ball produce exactly the pinball scramble the L1 open question worries about. Real players can't do that: they can only strike when a foot is planted and the ball is in a strikeable volume relative to that foot.

So players carry a stride phase (~0.25 s per step at sprint, longer when slow), and a strike is legal only near a plant. Off-phase, a player can reach the ball but only *scuff* it — a low-quality contact with large error. Deliberately arriving in phase is what "adjusting your feet" is, and getting it wrong is what a miskick is.

```gdscript
class_name StrikeWindow
static func phase_at(p: PlayerState, tick: int) -> float          # 0..1 within stride
static func quality(p: PlayerState, ball: BallState, tick: int) -> float  # 0=scuff, 1=clean
```

This gate feeds every mechanic below — kick, header and dribble all consult it. It's also the main dial if matches feel frantic: lengthening the window makes play cleaner and slower, shortening it makes it scrappier.

### 3.5 Kick model

```gdscript
func resolve(s: WorldState, kicker: int, intent: KickIntent, rng) -> KickImpulse
```

Direction and power error are Gaussian, with σ built from independent contributions rather than one skill multiplier: strike quality (3.4), body orientation vs intended direction, weak foot, ball speed and height at contact, and nearest-opponent pressure. Attributes enter per intent type — `finishing` for shots inside the box, `long_shots` outside, `short_passing`/`long_passing` by distance, `crossing` for wide lofted balls, `curve` for the spin the player can impart.

Because error sources are additive in variance, a well-set-up strike by a good player is accurate and an improvised one under pressure is wild, with no explicit branching.

*Bands: `pass_30m_ground_unpressured` 0.85–0.92; `shot_12m_unmarked` 0.22–0.32 (against a measured 13% for all 12–18 yd shots — see 1.7.8).*

### 3.6 First touch

Incoming speed, height, angle and strike quality in; residual ball velocity out. A good touch kills pace and leaves the ball inside the control radius in the direction the player is already moving; a poor one leaves it 3 m away with the defender favourite.

`first_touch` sets damping efficiency and directional error. Aerial and bouncing receptions are strictly harder — the height term should dominate, since that's where real turnovers come from.

No possession is conferred. The ball is loose after a touch exactly as before it; the only difference is whether it's loose somewhere useful.

*Band: `first_touch_under_pressure` retained 0.70–0.80.*

### 3.7 Dribbling

A control loop, not a state. Push cadence scales with speed: at sprint, a touch every ~2 strides pushing the ball 3–4 m ahead; at walking pace, touches every stride at 0.5–1 m. `close_control` sets push-distance error and how tight the cadence can be at high speed; `agility` sets how sharply the carrier can change the push direction.

The emergent property to watch for: a sprinting dribbler pushes the ball far ahead and is genuinely vulnerable to an interception the tick after the touch. That's real football, and it should show up as a measurable turnover rate rather than as an occasional visual accident.

### 3.8 Heading

Contact volume between roughly 1.7 m and 2.5 m depending on jump. Jump timing is gated like a strike window — mistimed jumps produce weak contacts, not misses, so the ball still goes somewhere.

Redirection restitution ≈0.5 plus a power term from `jumping`, `strength` and closing speed. Attacking headers aim; defensive headers clear for distance and height. `heading` sets both power and directional error.

### 3.9 Goalkeeper hands

Catch volume from `reach` and dive extent; dive initiation gated by `reflexes` against ball flight time, so a keeper genuinely cannot reach a well-struck ball from close range — the save rate falls out of geometry rather than a probability.

Catch / parry / punch is chosen from ball speed and `handling`. Parry direction is the tell: good keepers push wide, weak ones parry into the six-yard box. Rebounds are live and free, which makes them a real source of goals — the reason the stub already parries ~25% of the time (2.5).

*Band: `one_v_one_gk` 0.30–0.38.*

### 3.10 Replacement order and calibration

Retire stubs in prerequisite order, one at a time, each gated on its own scenario before moving on:

`KICK → FIRST_TOUCH → DRIBBLE → HEADER → GK_HANDS`

(`BALL_PHYSICS` and `LOCOMOTION` are already real from item 2.)

**Expect predictable, temporary bias at every intermediate step, and do not tune it away.** With `KICK` real and `FIRST_TOUCH` still stubbed, passes arrive with real error but are received perfectly, so completion reads *high*. When `FIRST_TOUCH` goes real, it drops — possibly below band — until `DRIBBLE` follows. Tuning the kick model to fix a number that a downstream stub is distorting is precisely the failure mode this whole architecture exists to prevent.

**The rule: tune a mechanic only against its own scenario at its own pinning.** Full-match numbers are read at each step but not acted on until the whole layer is real.

The checkpoint that matters is after `DRIBBLE`: run a full match at real-item-3 pinning and watch it. That's the first honest test of the free-ball decision. If it reads as pinball, the L1 open question says the fix is off-ball spacing (item 7) and the strike window (3.4) — not re-gluing the ball.

**If both fail — the fallback, named in advance.** Widening strike windows and fixing spacing are the first two responses. If a full match at real item-3 and item-7 pinning still reads as pinball, the fallback is a **carrier bias**: a small force on the ball toward the last deliberate toucher, decaying with distance, capped well below what would let a player drag the ball around. The ball stays a free body under the same integrator, it can still be intercepted mid-cadence, and no code sets its position — but touches are slightly stickier.

This is a real departure from the L1 rule and goes in the trade register with its magnitude recorded. Naming it now is deliberate: the failure mode is inventing something worse under frustration at 1am, and the difference between a capped, logged, tunable bias and quietly re-parenting the ball is the whole project.

---

## 4. Contest & possession

Files: `sim/mechanics/{interception,tackle,shield,ground_duel,aerial_duel,loose_ball}/`, `sim/core/reach.gd`, `sim/core/pressure.gd`

### 4.1 `TimeToReach` — the shared primitive

Before any contest mechanic, one function, because items 4, 6 and 7 all need the same answer and must not each invent their own.

```gdscript
class_name Reach
static func time_to_point(p: PlayerState, target: Vector3) -> float
static func can_intercept(p: PlayerState, b: BallState, horizon: float) -> InterceptSolution
```

Given current velocity, the acceleration curve and the lateral-acceleration cap from 3.3, how long until this player reaches this point? A player sprinting the wrong way is far from a point 5 m behind them, and turning radius is what makes that true.

Two properties it must have. **Conservative:** it may overestimate time slightly, never underestimate, or agents will commit to interceptions they cannot make and the sim fills with lunges at nothing. **Cheap:** this is the most-called function in the simulation — every agent evaluating every option consults it — so it's a closed-form approximation with no iteration, and it's the first thing to profile against the 1.10 budget.

An `InterceptSolution` carries the earliest interception point and time along the ball's predicted path, or none. Ball path prediction reuses the 3.1 integrator at a coarser step so prediction and reality can't drift apart.

**Factored, not per-query.** The expensive half of the solve depends only on the *player* — their velocity, acceleration curve and lateral-acceleration cap define a reachable-region envelope for a given time horizon, roughly an offset ellipse growing with time. That envelope is independent of which point is being asked about.

So build envelopes once per player per decision tick into a scratch buffer (like the pressure field, 4.7), and every subsequent query collapses to a point-in-envelope test of a few flops.

```gdscript
class_name Reach
static func rebuild_envelopes(s: WorldState) -> void      # once per decision tick, all 22
static func reachable_by(player_id: int, point: Vector3, t: float) -> bool   # ~0.1 µs
static func time_to_point(p: PlayerState, target: Vector3) -> float          # exact, rarer
```

This is a restructuring, not an approximation — identical answers, and it removes the multiplication by option count from the expensive half. 6.10 has the arithmetic for why it is not optional.

### 4.2 Interception

With a free ball this is the mechanic that generates most turnovers, and it needs no probability at all: if a player's capsule intersects the ball's swept path and `Reach` says they get there in time, contact happens. Whether they *control* it is 3.6's problem.

`anticipation` shifts *when* a defender starts moving, not whether the geometry works — that keeps the attribute honest and makes the resulting turnover rate emergent rather than tuned.

Interceptions of a dribbler's push touch (3.7) should be a meaningful share of the total. If they aren't, push distances are too short or defensive spacing is too loose.

### 4.3 Loose ball and pursuit

The default state of the simulation, not an edge case. Every active player continuously holds a `Reach` estimate to the ball; pursuit commitment is a function of that estimate relative to the best opponent's, plus `work_rate` and `anticipation`.

The behaviour to get right is *not* committing: when a teammate is clearly favourite, the second player should shape to receive rather than converge. Without that, every loose ball draws a crowd, which is the visual signature of the pinball failure mode.

*Band: `loose_ball_scramble` resolved within 90 ticks, 0.90+.*

### 4.4 Tackles

A tackle applies an impulse to the ball and does not transfer possession — there is no possession to transfer. Success means **dislodged**, and the ball is then loose for whoever reaches it, which is frequently neither player. That falls straight out of the free-ball rule and is one of the places it pays off: scrappy midfield sequences appear without being scripted.

Inputs: closing speed, approach angle, ball position relative to both players, `tackling` vs `close_control` and `strength`. Output: a ball impulse plus a `ContactRecord` (4.9).

### 4.5 Shielding

Not a mechanic so much as a consequence: a carrier who keeps their body between opponent and ball makes the opponent's `Reach` to the ball longer, because the capsule is in the way. It needs a body-orientation term in the carrier's off-ball movement and nothing else — no shielding state, no special case.

Worth building explicitly only if 4.4 shows carriers being dispossessed at an unrealistically high rate.

### 4.6 Aerial duels

Contest at the contact volume from 3.8. Winner is whoever's head reaches the ball's position soonest at sufficient height — `jumping`, timing relative to ball arrival, and standing position. `strength` biases contested jumps by displacing the weaker player's takeoff point slightly.

Losers should still sometimes get a weak contact rather than missing cleanly, since flick-ons and partial clearances are a real source of second balls.

*Band: `aerial_duel_back_post` attacker wins 0.40–0.50. Note aerial duels are matched pairs, so the league-wide rate is exactly 50% by construction — only role-specific splits are informative.*

### 4.7 Pressure field

Computed once per tick, consumed by 3.5's kick error and by item 6's decisions. One definition, one computation, no per-system reinvention.

```gdscript
class_name Pressure
static func rebuild(s: WorldState) -> void      # once per tick, into a scratch buffer
static func on(player_id: int) -> float          # 0..1
```

Per-player scalar from nearest-opponent distance, closing speed and angle relative to the player's facing — pressure from behind is worse than pressure in front. Cached per tick (1.10, lever 6), never recomputed per query.

This is the main coupling between item 4 and everything above it, so it's worth defining before item 6 rather than during it.

### 4.8 Simultaneous contact and determinism

Two players' capsules can both intersect the ball inside one 240 Hz sub-step. Resolving this by iteration order is a silent determinism bug that will surface as irreproducible replays weeks later.

Resolution: the swept test already yields a continuous time-of-impact within the sub-step, so order by earliest TOI, then by player index as a tiebreak on exact ties. The first contact applies its impulse; the second is re-tested against the updated ball state and usually no longer connects.

Player index as the final tiebreak does slightly favour lower indices, i.e. the home team. At exact-tie frequency this is negligible, but it should be *measured* once on a `reference` batch rather than assumed — if home advantage shows up in a symmetric fixture, this is a candidate cause.

### 4.9 Contact records — the boundary with item 5

Tackles and collisions emit a record; they never judge legality. The referee (item 5) consumes records and decides.

```gdscript
class_name ContactRecord
var aggressor: int
var victim: int
var ball_played_first: bool
var closing_speed: float
var approach_angle: float      # from behind is the aggravating case
var contact_point: Vector3
```

Keeping judgement out of the physics means foul rates can be tuned in item 5 without touching a single tackle parameter — and, since fouls are stubbed while item 4 is being built, it means the stub can consume the same records.

### 4.10 Replacement order and expected bias

`INTERCEPTION → LOOSE_BALL → SHIELD → TACKLE → AERIAL_DUEL`

Anticipated distortions at intermediate pinnings, listed so they aren't mistaken for regressions:

- **`TACKLE` real, `FOUL` stubbed:** tackles are never punished, so defenders tackle freely and turnovers read high. Do not compensate in the tackle model — item 5 fixes it.
- **`INTERCEPTION` real, `OFF_BALL` stubbed:** formation-spring defenders sit in passing lanes by accident, so interceptions read high. Falls to realistic levels in item 6.
- **`AERIAL_DUEL` real, `SET_PIECE_*` stubbed:** aerial volume is far below final, so the scenario band is the only trustworthy signal here.

Same rule as 3.10: tune against the mechanic's own scenario at its own pinning. Full-match contest metrics only become meaningful after item 6.

---

## 9. Compression & entertainment tuning

Files: `sim/match/tempo.gd`, `sim/match/stamina.gd`, `sim/match/momentum.gd`, `configs/compression.json`

### 9.1 The compression budget

The arithmetic that constrains items 6 and 7, which is why this item is planned before them.

| | Real football | This sim | Ratio |
|---|---|---|---|
| Match duration (elapsed) | ~5,900 s | 720 s | 8.2× |
| Ball in play | ~3,300 s (56%) | ~610 s (85%) | 5.4× |
| Shots (both teams) | ~25 | ~13 | — |
| Seconds of play per shot | ~132 | ~47 | **2.8×** |
| Seconds of play per goal | ~1,220 | ~175 | **7.0×** |

So roughly **2.8× the chance density per second of football played**. Where it comes from — note the ordering, which changed when match length went from 9 to 12 minutes:

| Lever | Gain | Realism cost |
|---|---|---|
| Dead-time compression (9.3) | ~1.4× | None to play itself |
| Space and line height (9.5) | ~1.6× | Style, not correctness |
| Directness (9.4) | ~1.25× | Style, not correctness |
| Residual conversion inflation | **see below** | **Item 3's conversion bands** |

Product ≈ 2.8×, with **no conversion inflation at all** — the entire compression is now paid for in playing style, and every `preserved` band in item 3 can hold at its real value. That is the main dividend of 12 minutes over 9.

**Reversed after measuring items 1–5.** The three style levers above all live in items 6, 7 and 9. With only items 1–5 built, none of them exist yet, and the measured match is 8–10 shots at a real conversion of 0.12 — about 1.0 goals. The decision taken is that **the goal total is the target that wins**, so conversion is inflated now, by an explicit dial, rather than waiting for the style levers to be built:

| | Value |
|---|---|
| Dial | `compression.conversion_inflation` in `SimConfig` |
| Applied at | shot direction error (`KickPhysical`), goalkeeper dive coverage and set position (`GkHands*`, `GkPositioningStub`) — split evenly, `1/sqrt(inflation)` each |
| Default | `1.0` — the honest physical model, which is what every scenario measures |
| Match value | set in `configs/baseline.json`; see `plans/TRADE_REGISTER.md` for the magnitude and its cost |

The dial is deliberately **one named number in one place**, not a set of quietly-shifted coefficients, so that when items 6, 7 and 9 deliver their share of the 2.8× the inflation can be wound back down and the item 3 bands recovered. It is off in scenarios by construction: they build a plain `SimConfig`, so the isolation tests keep measuring the real model.

Space is now weighted above directness, and the reason is 7.10: both raise chance density, but directness does it by making possessions shorter and more numerous, while space does it by making possessions likelier to end in a shot at the same length. Only the second preserves pass chains. Rejected levers: speeding up players (breaks 3.3's bands and is immediately visible), shrinking the pitch (buys ~5%, not worth the geometry churn). Inflating conversion was also on this list, and has been **taken off it** — see the reversal above. It does break item 3's conversion bands, which is the price knowingly paid.

### 9.2 Invariant classification

Every metric in the 1.8 registry gains a compression class, and the report treats the three differently:

- **Preserved** — must match reality: pass completion %, duel win %, sprint speeds, pass flight times, foul rate *per contact*.
- **Compressed** — expected to differ, bands set at compressed values: shots, passes, possessions, touches, distance covered, fouls per match.
- **Targeted** — tuned directly to a design number: goals per match, lead changes, chance gap (9.9), and — **since the 9.1 reversal** — shot conversion by zone and save %, which move with `compression.conversion_inflation` rather than with reality.

Moving conversion and save % out of `preserved` is not a relaxation of the rule; it is the rule working. A number that a compression dial is *allowed* to move cannot also be a number whose movement is a bug, and the report has to know which it is. Their honest values remain measurable at any time by running the item 3 scenarios, where the dial is 1.0.

A preserved metric drifting is a bug. A compressed metric drifting is expected. Without this classification the report is unreadable, because half the numbers are *supposed* to be wrong relative to real football.

### 9.3 Dead-time compression

The free lever: real football is dead ~39% of the time, and none of that is football.

Throw-ins, goal kicks and free kicks restart in 2–4 s rather than 15–30. Goal celebrations run ~5 s. Keepers release within ~3 s of gathering. Target ~85% ball-in-play.

This is the only compression that costs nothing in the play itself — a fast throw-in is still a real throw-in. Take all of it before touching anything else.

Restart speed is scaled by a single `restart_urgency` multiplier so item 5's choreography is written once at realistic timings and compressed here.

### 9.4 Possession structure — the main lever

Directness is where the remaining compression lives. Real matches contain long stretches of sterile circulation; a possession that ends in a shot is ~12% of possessions, but a *transitional* possession converts to a shot at 25–30%.

So: bias heavily toward transition. Fewer sideways and backwards passes in the middle third, forward option weighted up in item 6's decision scoring, quicker vertical progression from the keeper. Some circulation stays — a match with zero build-up looks like a different sport — but it becomes the exception.

The knobs live in item 7 (`directness`, `progression_threshold`, `press_trigger_distance`) and are *set* here against the compression budget. That ordering is deliberate: item 7 exposes them, item 9 owns their values.

*Target: mean possession ~13–14 s, ~45 possessions per match, ~29% ending in a shot, ~165 passes.*

### 9.5 Space creation

Higher defensive lines and lower compactness produce more transitions and more space to run into, which raises chance density without touching any model.

Costs: more offside calls and more direct balls in behind. Both are realistic behaviours, just at elevated frequency — set the offside band as *compressed*, not *preserved*.

### 9.6 Stamina must be distorted, and that should be explicit

Players run for 720 real seconds, not 5,400. Real stamina curves would barely register — fatigue would never arrive, and late-match tiredness is a significant part of why real matches open up.

So stamina depletes on a curve calibrated to 720 s, meaning fatigue accumulates ~7.5× faster per unit of physical work than reality. **This is a dramatic device, not a simulation of fatigue**, and it belongs in the trade register (9.10) rather than being quietly presented as realistic.

Implementation note: depletion is per *tick*, calibrated in real seconds. The game clock stays display-only per 1.2 — nothing here reads it, and substitution timing (9.8) is expressed in ticks, not minutes.

### 9.7 Momentum and scoreline response

Teams chasing a deficit push their line up, commit more players, and accept more risk; teams protecting a lead drop and slow restarts. These are real behaviours, and they conveniently produce late-match openness.

`momentum` as a slow-moving per-team scalar driven by recent chances and the scoreline, feeding item 7's line height and directness.

The honesty question is whether momentum ever affects *execution* — whether a trailing team's shots convert better. Recommendation: no. Let momentum change behaviour only, never model quality. Rubber-banding conversion is the point where "entertaining" becomes "rigged", and it's very hard to unwind later once other tuning has adapted to it.

### 9.8 Substitutions

Five substitutions across three windows, timed in ticks against equivalent game-clock points. Fresh legs against 9.6's compressed stamina curve produce a visible late-match effect, which is most of why subs matter here.

### 9.9 Entertainment metrics

"Entertaining" has to be measurable or it can't be tuned, and goals per match alone doesn't capture it — 3.5 goals all inside ten minutes is a worse match than 3.5 spread across ninety.

| Metric | Definition | Target |
|---|---|---|
| Max chance gap | Longest stretch with no shot or clear chance | < 12 game-min (~95 real s) in 80% of matches |
| Chance distribution | Gini coefficient of chance timing | < 0.35 |
| Lead changes | Per match | ≥ 0.8 mean |
| Late drama | Share of matches with a goal in the final quarter | > 35% |
| Goalless share | Share of 0–0 matches | < 4% (real ~8%) |
| Blowout share | Share with margin ≥ 4 | < 6% |

Derivation, since the number is easy to get wrong: 13 shots across 5,400 game-seconds is a **mean** gap of ~415 game-seconds (~7 game-min, ~55 real s). The target is therefore expressed as a multiple of the mean — no barren stretch beyond ~1.7× mean — not as an absolute that would silently demand four times the shot count.

Max chance gap is the one to watch. It's the metric that catches "the models are all correctly calibrated and the match is boring", which is a failure that every realism band in the plan would otherwise pass.

These are `targeted` metrics and get gate batches like any other.

### 9.10 Tuning protocol and the trade register

Tuning happens **only after items 3–8 are real and their preserved bands are green**. Compression tuning against partly-stubbed layers tunes the stubs.

Order: dead time → possession structure → space → residual conversion, i.e. cheapest realism cost first. Stop as soon as the 9.1 budget is met; unspent compression is realism kept.

Maintain `docs/trade-register.md`: every deliberate departure from realism, with the entertainment gain it buys. Current entries would be compressed stamina (9.6), elevated offside frequency (9.5), suppressed sterile circulation (9.4), and any residual conversion inflation. The register exists so that when a match looks subtly wrong in six months, the list of known distortions is written down rather than remembered.

---

## 6. Agent AI

Files: `sim/mechanics/{on_ball_decision,off_ball,gk_positioning}/`, `sim/ai/{options.gd,value.gd,belief.gd,assignment.gd}`

### 6.1 Decision architecture

Utility scoring over an enumerated option set, evaluated at 10 Hz staggered by `player_id % 6` (1.2). No behaviour trees, no state machines — a state machine encodes *when* to do things, and here the interesting question is always *which is best right now*, which is a scoring problem.

```gdscript
class_name Decision
var kind: int              # PASS, SHOOT, DRIBBLE, CLEAR, HOLD, MOVE
var target: Vector3
var target_player: int
var score: float
var committed_until: int   # tick
```

Options are scored, the best is committed to, and commitment persists (6.5) rather than being re-derived every decision tick.

### 6.2 Internal models fitted from the sim's own output

The agent needs to answer "will this pass arrive?" and "is this shot worth taking?" in microseconds. Those estimates must match what the physics layer *actually does*, or agents systematically misjudge — attempting passes the kick model can't complete, declining shots it converts well.

**The scenario harness already produces exactly this data.** Sweep `pass_30m_ground_unpressured` and its siblings across distance, angle, pressure and defender geometry; fit a coarse lookup table; ship the table as the agent's internal model.

```gdscript
class_name Belief
static func pass_success(from: Vector3, to: Vector3, pressure: float, skill: float) -> float
static func shot_value(from: Vector3, gk: PlayerState, pressure: float, skill: float) -> float
```

Two consequences worth stating plainly. First, the models are **regenerated whenever item 3 changes** — a build step reading `runs/scn-*/`, not hand-maintained constants, or they silently rot. Second, the internal model is deliberately *imperfect*: `decisions` and `composure` scale noise added to the estimate, so weak players misjudge in a way that produces football-shaped mistakes rather than random dice rolls.

**Breaking the fitting loop.** Some scenarios pin item-6 mechanics real (`through_ball_channel`), so fitting beliefs from *all* scenario output would be circular: fit → agents change → scenario results change → refit, with no guaranteed fixed point.

Rule: **beliefs are fitted only from scenarios that pin no mechanic above layer 4.** Those results depend on physics and contest only, so the fit is one-directional and terminates. Scenarios flag this with `belief_source: true`, and 1.7.1's `validate()` rejects the flag on any scenario pinning a layer-5+ mechanic real.

The cost is that beliefs are blind to team context — they cannot learn "this pass is risky because our shape is stretched". The pressure field (4.7) is passed in as an explicit input to compensate, since it is layer-4 and therefore agent-independent. Anything beyond that is item 6.4's job, not the belief model's.

### 6.3 Option enumeration

Bounded, because this set size multiplies straight into the perf budget (6.10):

- Passes: each teammate with a viable lane, plus ~4 space targets (ahead of runners) — capped at 8.
- Dribble: 3 directions (forward, and two angled away from nearest pressure).
- Shoot: 1, only inside a distance/angle envelope.
- Clear: 1, only when under real pressure in own third.
- Hold: 1.

~14 options typical. Cheap pre-filters run first: no pass evaluated if the lane is obviously blocked, no shot if `Reach` says a defender intercepts within 3 m.

### 6.4 Scoring with expected threat

Every option is scored as `P(success) × V(resulting state) − P(failure) × V(opponent state from turnover)`.

`V` is a pitch-value grid — expected-threat style, a coarse grid over the pitch giving the probability a possession starting there ends in a goal. Generate it from the sim's own `reference` batches so it reflects this simulation rather than real football.

This one *is* genuinely circular — the grid comes from matches played by agents that use the grid — and unlike 6.2 it cannot be broken by restricting the source, because pitch value is inherently a team-behaviour quantity. So it is handled as a **bounded outer loop instead of a live one**:

1. Seed from real-football xT values.
2. Freeze the grid for the duration of an item's work. Nothing refits mid-tuning.
3. Refit once at each item boundary from that item's `reference` batch.
4. Compare successive grids; stop when max cell change is under ~5%. Expect convergence in 2–3 refits.

Freezing during tuning is the part that matters: a grid that moves while you tune makes every measurement chase itself.

Including the turnover term is what produces sane risk behaviour without special cases: a centre-back plays safe because a failed pass in their own third has a large negative value, and the same code makes a winger try the low-percentage cross because the downside is small.

`aggression` and the momentum scalar (9.7) shift the weight on the turnover term — which is exactly how a trailing team starts taking risks, with no separate "chasing the game" mode.

### 6.5 Commitment, timing and looking up

Re-deciding freely every 100 ms produces dithering — a player oscillating between two passes and executing neither. Three mechanisms:

- **Commitment window:** a chosen option holds for a minimum duration unless its score collapses below a threshold.
- **Execution over ticks:** committing to a pass means moving into position and waiting for a strike window (3.4). The decision layer sets intent; item 3 executes it. A pass can therefore *fail to happen* because the player never got in phase, which is realistic and should be counted as an event.
- **Scan delay:** a player who has just received the ball has a stale belief for ~0.3 s, so head-up awareness is a consequence of `anticipation` rather than a special case. This is where "under pressure, no time to look up" comes from.

### 6.6 Off-ball attacking movement

Runs in behind, into channels, checking to feet, holding width, occupying a defender. Each candidate movement is scored by how much it raises the *team's* option value — a run that drags a centre-back away scores even if the runner never receives.

Coordination needs a light claim mechanism: a deterministic per-channel claim, resolved in player-index order, so two strikers don't make the same run into the same space. Full multi-agent coordination is out of scope; the claim is enough to avoid the obvious visual failure.

### 6.7 Off-ball defensive movement

Marking assignment is a bipartite matching problem solved every ~1 s. Greedy nearest-first is deterministic, cheap and good enough; a full Hungarian solve is not worth the cost at 11 players. Assignment iterates in sorted player-index order — never over an unordered collection (1.3).

Press triggers on a threshold combining ball position, carrier orientation (facing own goal is a trigger), and pass-lane coverage by teammates. `work_rate` scales press frequency; `anticipation` scales trigger timing.

Cover and balance fall out of scoring positions by risk exposure rather than being explicit roles.

### 6.8 Goalkeeper positioning

Position on the angle bisector at a depth from shot distance and support. Sweeping is a `Reach` comparison: if the keeper reaches a through ball before the attacker, come; `gk_positioning` and `anticipation` set the margin demanded before committing, so weak keepers get caught in no-man's land — a realistic failure produced by a parameter, not scripted.

Distribution chooses between fast throw, short roll and long kick using the same 6.4 scoring, which is where 9.4's directness bias enters at the start of possessions.

### 6.9 Perception and belief

Agents do not read `WorldState` directly. They read a belief: positions carry error growing with distance and with being outside the field of view, refreshed on scan (6.5).

This is the honest source of bad decisions. A midfielder plays a pass into a defender who moved while unobserved — a football mistake, not a dice roll. `anticipation` and `decisions` reduce belief error.

Keep it cheap: one belief refresh per agent per decision tick, error sampled from `Stream.DECISION`, no per-tick tracking of 21 other players.

### 6.10 Performance — where the budget is actually spent

This item dominates the 1.10 budget, and the arithmetic decides an architectural question rather than a tuning one.

**Correction after items 1–5 were measured (L3 6.10.1).** The 4.8 s per-match budget below assumed items 1–5 would fit inside it. They do not: the 500-match gate batch measured ~40 core-seconds per match, ~18× realtime against the 150× target. The architectural conclusion in this section is unaffected — factored `Reach` is still a requirement rather than an optimisation, and item 6's own cost is still ~6 s — but the budget item 6 is held to is now relative (no more than +50% per match against `runs/reference-item5/`), not absolute.

Per match: 22 agents × 10 Hz × 720 s = **158k decisions**, × ~14 options = **2.2M option evaluations**, each testing reachability against several opponents → **~6.6M reachability queries per match**.

| Approach | Cost per match | Against a 4.8 s budget |
|---|---|---|
| Full solve per query (~1.5 µs) | ~10 s | **2× over budget on one function** |
| Factored envelopes (4.1) | ~1 s | ~20% of budget |

Naive `Reach` does not fit — not "is slow", does not fit. The factored form is 158k envelope builds per match (22 players × 10 Hz × 720 s at ~2 µs ≈ 0.32 s) plus 6.6M point-in-envelope tests at ~0.1 µs ≈ 0.66 s. **So 4.1's factoring is a requirement, not an optimisation**, and it is output-preserving: same answers, restructured.

That resolves the budget without touching anything that changes results. The remaining levers stay in reserve:

*Output-preserving — apply freely:*
1. Cache the pressure field and belief refreshes (4.7, 6.9); the spec already says once per tick.
2. Reuse envelopes across all agents deciding on the same tick.

*Output-changing — gated by a neutrality test (1.6):*
3. `Reach` envelope quantisation to a coarse grid. Likely passes neutrality at 0.25 m; run the test rather than assuming either way.
4. Harder option pre-filters (6.3).
5. Decision LOD at 5 Hz for distant agents.
6. Pass-target cap 8 → 6.

**Build 3–6 as config flags that exist and are off.** The real cost of "can't adopt later" is refactoring a decision loop that never anticipated LOD — not the behaviour change itself. With the branch and the constants present from day one, adopting one later is a config edit plus a neutrality test: hours, not a re-baseline. Design for them, ship them disabled.

If a lever fails neutrality and is needed anyway, re-baselining is an unattended 2-hour `reference` run plus retuning whatever drifted. Most bands are external targets — real pass completion does not move because quantisation changed — so the blast radius is smaller than it first appears.

### 6.11 Replacement order

`OFF_BALL → ON_BALL_DECISION → GK_POSITIONING`

Off-ball first: on-ball decisions scored against formation-spring teammates are scored against a fiction, and would be tuned to compensate.

This is the first item where full-match metrics start becoming meaningful — possession share, pass counts and field tilt have no valid stub reference (2.9), so their bands are established *here*, and item 7 then tunes against them.

---

## 7. Team shape & phases of play

Files: `sim/mechanics/{team_shape,press,phase}/`, `sim/tactics/{formation.gd,roles.gd,knobs.gd}`

### 7.1 Formation as a soft positional field

Not slots. Each player has a home position that translates and deforms with ball position, phase and team scalars — a field the player is drawn toward, competing with the local opportunity terms from item 6.

```gdscript
class_name Formation
func home_position(role_idx: int, ball: Vector3, phase: int, k: TeamKnobs) -> Vector3
func zone_radius(role_idx: int, phase: int) -> float
```

Ball-relative translation is what makes a back four shuffle across as the ball moves wide, with no shuffling logic written anywhere.

### 7.2 Team scalars

Three numbers do most of the work, held per team and varying by phase:

- **Line height** — defensive line distance from own goal (25–60 m).
- **Vertical compactness** — distance from defensive line to forward line (25–45 m).
- **Width** — lateral spread (35–60 m).

These are the primary levers item 9 sets values for (9.5). Everything else in this item is structure that makes them meaningful.

### 7.3 Phase detection

A deterministic classifier from possession, ball position and time since turnover:

```gdscript
enum Phase { BUILD_UP, PROGRESSION, FINAL_THIRD, ATTACK_TRANSITION, DEFEND_TRANSITION, SET_PIECE }
```

Transition phases are **time-boxed** — roughly 5 s after a turnover, then the team settles into the possession-appropriate phase. Hysteresis on the thresholds, or teams flicker between phases at zone boundaries and shape oscillates visibly.

Transitions matter disproportionately: they are where 9.4's compression is won, since a transitional possession converts to a shot at 2–3× the rate of a settled one. The 5 s window is one of the most consequential numbers in the whole tuning surface.

### 7.4 Phase-specific targets

Each phase supplies its own scalar triple and role weights. Build-up is wide and deep; progression narrows; final third pushes the line up and commits runners; defensive transition collapses compactness hard and drops the line.

### 7.5 Press coordination

Pressing is a team behaviour, not 11 individual decisions — uncoordinated pressing is how you get the pinball look with everyone converging.

One presser is designated per trigger; the rest take cover-shadow positions cutting the carrier's best options, informed by the same 6.4 values the carrier is using. `work_rate` sets participation, `aggression` sets trigger aggression, and the team knob sets trigger distance.

*Band: PPDA in a realistic range for the declared press intensity.*

### 7.6 Reconciling shape with opportunity — the core problem

Item 6 scores individual options; item 7 wants collective structure. Getting the combination wrong produces one of two recognisable failures: shape as a hard constraint gives robotic players returning to slots while the ball rolls past, and shape as a weak suggestion gives shape dissolving into 22 players chasing the ball.

The resolution: shape contributes a **term** to the off-ball score, weighted by distance from the ball.

```
w_shape = f(distance_to_ball, phase, role_discipline)
```

Near the ball, opportunity dominates and a full-back can push 30 m upfield. Far from the ball, shape dominates and the far-side centre-back holds position regardless of what's happening. That's how real football works, and it's a single weighting function rather than a mode switch.

`role_discipline` per role is what distinguishes a holding midfielder from a box-to-box one, with no separate behaviour code.

### 7.7 Roles

A role is a weight bundle over item 6's scoring terms plus a formation offset — not behaviour. Minimum viable set: GK, CB, FB, DM, CM, AM, W, ST. Specialist variants (inverted full-back, target man) are the same machinery with different weights, deferred until the base set reads correctly.

### 7.8 Team identity presets

Answers the L1 open question. Identity is a named bundle of 7.2 scalars, 7.5 press settings and 7.7 role weights — `high_press_direct`, `low_block_counter`, `possession_patient`.

Both teams run identical code; **all asymmetry comes from parameters only.** This matters for 4.8: if home advantage appears in a symmetric fixture with identical presets, it's a bug, and that diagnosis only works if the code path is provably shared.

### 7.9 Knob registry — the contract with item 9

Item 7 exposes; item 9 owns the values. The registry is explicit so that contract is checkable:

| Knob | Range | Set by |
|---|---|---|
| `line_height` (per phase) | 25–60 m | 9.5 |
| `compactness` (per phase) | 25–45 m | 9.5 |
| `width` (per phase) | 35–60 m | 9.5 |
| `directness` | 0–1 | 9.4 |
| `progression_threshold` | 0–1 | 9.4 |
| `press_trigger_distance` | 5–25 m | 9.4 |
| `transition_window` | 3–8 s | 9.4 |
| `role_discipline` (per role) | 0–1 | item 7 |
| `restart_urgency` | 0.2–1.0 | 9.3 |

Anything item 9 needs that isn't here is a gap in item 7, not a reason for item 9 to reach inside item 6.

### 7.10 Calibration — and a tension the compression budget creates

This is where possession-shape metrics get their first valid bands (2.9 marked them invalid against the stub reference).

Deriving from 9.1's budget, with `r` as the share of possessions ending in a shot:

```
passes per possession ≈ BIP × r / (shots × 3.7 s)   ≈ 12.7 × r     (at 610 s BIP, 13 shots)
```

Real football checks out against the same formula at ~4.3. So chain length is governed almost entirely by `r`, and `r` is raised by *space*, not by directness — directness raises chance density by increasing possession count, which cuts chains.

*Bands: ~45 possessions, mean 13–14 s, r ≈ 0.29, ~165 passes, ~3.7 passes per possession, field tilt ~55% for the stronger side.*

At 3.7 against a real 4.3 this is direct football, but recognisably football — comparable to a high-tempo Premier League match rather than to a different sport. At 9 minutes the same derivation gave 2.3, which is shorter than a real counter-attack sustained for a whole match; that gap is why match length was moved to 12 minutes.

The residual 0.6-pass shortfall goes in the 9.10 trade register rather than being tuned away, since closing it fully would cost either shots or another three minutes.

---

## 5. Rules, referee & restarts

Files: `sim/rules/{boundary,offside,foul,advantage,cards,restart,clock}.gd`

### 5.1 Boundary and goal detection

Must run at sub-step resolution, not per tick. At 30 m/s the ball travels 50 cm per base tick, so a ball can cross the line and return between two samples. The swept path from 3.2 already gives a continuous segment — test that segment against the line planes and take the crossing point.

Whole-ball-over-line means testing against the line inset by the ball radius. Goal detection is the same test against the goal mouth volume, with the crossing time recorded so the event log carries the exact tick.

### 5.2 Offside

The fiddliest rule in the plan, and the one most likely to consume unplanned time.

Two-stage, because the laws are two-stage. At the kick instant, capture a snapshot: every attacker's position against the second-last defender and the ball. That snapshot is stored on the pass. Offside is then *adjudicated later*, when a flagged attacker touches the ball or interferes with play.

```gdscript
class_name OffsideSnapshot
var offside_players: PackedInt32Array
var taken_at_tick: int
var pass_id: int
```

Deliberate simplifications: "interfering with an opponent" reduces to a proximity-and-line-of-sight test against the keeper; deflections off defenders reset the snapshot, deliberate plays by defenders clear it. Both are approximations of genuinely ambiguous law, and both go in the trade register.

Offside frequency is a `compressed` metric (9.5) — higher lines mean more calls, and that's expected.

### 5.3 Fouls

Consumes `ContactRecord` (4.9) and nothing else. Foul probability from closing speed, approach angle, whether the ball was played first, and contact point, scaled by `aggression` and `tackling` — a skilled tackler commits fewer fouls for the same attempt.

Foul rate *per contact* is `preserved`; fouls per match is `compressed`.

### 5.4 Advantage

A deferred whistle with a rewind window: on a foul, hold for ~2 s of sim time. If the fouled team retains and progresses, play on and log the foul as advantage-played; otherwise rewind to the foul position and restart.

Rewind needs a snapshot from 1.5 at the foul tick. This is the only place in the sim that rewinds state, so it's worth keeping the window short and the mechanism isolated.

### 5.5 Cards

Accumulation on the referee's per-player record. Second yellow and straight red both reduce the team to ten, which item 7 must handle — a formation with a missing role, not a crash. Denial of an obvious goalscoring opportunity is a geometry test against `Reach` and the goal.

Red cards are rare (~0.15/match), so their band needs a `reference` batch to be meaningful at all (1.7.6).

### 5.6 Restart choreography

Each dead-ball type: taker selection, ball placement, minimum opponent distances, wall formation, and the resume condition. Written at *realistic* timings and compressed by `restart_urgency` (9.3), never written pre-compressed.

The taker-selection rule needs care with a free ball — the nearest player is often not the right taker, and a keeper walking 40 m for a goal kick is dead time you're paying for.

### 5.7 Timekeeping

Halves in ticks (21,600 each). Stoppage time accumulated from dead-ball duration, scaled the same way, and **capped at 25% of the half** — without a cap a scrappy match inflates its own length without bound, which showed up immediately in implementation as 54,000-tick matches. The whistle cannot blow during an active attacking possession — a real convention, and one that materially helps 9.9's late-drama metric.

### 5.8 Referee fallibility

A design decision, not a modelling one. Recommendation: **offside near-perfect, foul judgement imperfect.** Wrong offside calls that disallow goals are the single most frustrating outcome for a spectator, and you have no VAR narrative to absorb them. Marginal foul decisions, by contrast, add texture at low cost.

If enabled at all, referee error is `targeted`, tuned for entertainment, and logged in the trade register.

### 5.9 Replacement order

`RESTART → FOUL → OFFSIDE`

Restarts first because item 2's crude handler is load-bearing for every batch run. Offside last because it depends on real passing (item 3) and real off-ball runs (item 6) to be meaningfully testable — before those, an offside implementation is being validated against fiction.

### 5.10 Bands

Fouls per contact `preserved`; fouls, offsides, cards per match `compressed`. Watchdog firings (2.7) must be zero once item 5 is real — the crude handler's safety net should never trigger again.

---

## 8. Set pieces

Files: `sim/mechanics/set_piece_*/`, `sim/tactics/set_piece_book.gd`

### 8.1 Set pieces as a constrained mode

Freeze → arrange → execute → release into open play. Arrangement moves players to book positions over compressed time; execution hands back to the normal mechanics. Nothing about the ball changes — it stays free throughout, and the delivery is an ordinary kick with ordinary error.

The release moment matters: once the ball is struck, the mode ends immediately and open-play mechanics resume, or you get players standing in book positions during a live phase.

### 8.2 Corners

Delivery types (inswing, outswing, driven, short) chosen by taker `crossing` and `curve`. Defensive scheme is zonal, man, or mixed as a team parameter. Attacking runs are timed against ball flight, which means the run start is derived from the 3.1 trajectory rather than a fixed cue.

*Band: `corner_inswing` goal 0.02–0.04.*

### 8.3 Direct free kicks

Wall placement by geometry (covering the near post), keeper positioned for the uncovered side. Shot-versus-cross from distance and angle via item 6's scoring. Curve around the wall falls out of 3.1's Magnus term — no special case, which is one of the payoffs for modelling spin properly.

### 8.4 Throw-ins

Short and quick by default, since throw-ins are frequent and slow ones are the largest single dead-time cost. Long throws into the box only for specialists.

### 8.5 Penalties

Shooter selection by `finishing` and `composure`. Keeper dive committed before or at strike depending on `reflexes`; shooter placement error from `finishing` and `composure`. Conversion should land in 0.75–0.79 without being hard-coded — it's a good check that the underlying kick and GK models are calibrated.

### 8.6 Goal kicks and keeper distribution

Short build-up versus long, driven by 9.4's directness knob. This is one of the highest-leverage compression points, since it sets the starting shape of a large share of possessions.

### 8.7 Kickoffs

Match start, half-time, and after conceding. Trivial mechanically, but the post-goal kickoff is where 9.7's momentum response first becomes visible.

### 8.8 Goal share and its scheduling consequence

Real football takes ~25–33% of goals from set pieces — the 2025-26 Premier League produced 166 set-piece goals from 587, i.e. 28%, of which 105 came from corners. Target ~28%.

The consequence is worth stating plainly: **until item 8 is real, total goals will sit structurally ~25–28% below target**, and no amount of item 3–7 tuning should be used to close that gap. Item 9's final calibration cannot complete until item 8 lands.

### 8.9 Replacement order

`SET_PIECE_THROW → SET_PIECE_PEN → SET_PIECE_FK → SET_PIECE_CORNER`

Cheapest and most frequent first; corners last because they are the most choreographed and depend on real heading and aerial duels.

---

## 10. Presentation

Deliberately thin. This item touches nothing in `sim/`, and its sub-items are mostly independent.

### 10.1 View/sim separation

The view reads `WorldState` snapshots and interpolates between ticks at display framerate. Node3D instances are created and driven by the view layer only. No view code ever writes to sim state — enforced by the view holding a read-only handle.

### 10.2 Animation from simulated velocity

Blend trees driven by velocity, acceleration and stride phase (3.4), with foot IK for planting. No root motion anywhere — root motion would make animation an input to movement, inverting the dependency the whole plan rests on.

Stride phase is already simulated, so foot plants can align with actual strike windows. That's a meaningful visual payoff from a mechanic built for other reasons.

### 10.3 Broadcast camera

Framing that follows the ball with lead and damping. **Worth building early, out of order** — the camera is the instrument you judge every other item with, and a bad angle will make correct football look wrong.

### 10.4 HUD and clock

Scoreboard, ×7.5 game clock derived from `tick`, event ticker. Read-only from sim state.

### 10.5 Replay viewer

Reuses 1.5's snapshots and 1.7.9's trial replay. Scrubbing, slow motion, camera detach.

### 10.6 Audio and crowd

Last. Crowd reaction driven by the event log, which is already emitting everything needed.

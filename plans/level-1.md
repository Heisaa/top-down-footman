# 3D Football Match Simulation — Level 1 Plan

## Pitch

A 3D football match simulation in Godot 4 where a full match lasts 12 minutes of real time. Game-clock runs at 7.5× but play itself runs at normal speed — so events must be compressed, not animation. Matches are AI vs AI and watched, not played. The goal is entertaining, realistic-*looking* football with real-world statistical rates and a slightly inflated goal average.

## Assumptions

- 11v11, full-size pitch (105×68 m), standard laws including offside.
- Single friendly match only. No career, league, transfers, or manager layer in scope.
- No multiplayer, no networking, no player input during a match.
- Godot 4.x, pure GDScript. Sim core is plain data + a custom fixed-tick loop — **not** `RigidBody3D`/`CharacterBody3D`/PhysicsServer, and not one Node per player. Visuals are a separate layer that reads sim state.
- **The ball is always a free physical body.** It is never parented to a player, never carried, never teleported by a possession state. Players influence it only through impulses at contact. There is no `ball.owner` field anywhere in the sim; "possession" is a derived read-only query (last toucher + reachability), never an authority over ball position.
- Ball integration sub-steps at ≥240 Hz with swept-sphere collision against player capsules, so fast shots cannot tunnel. Body contact is always live — deflections and ricochets off unaware players are intended behaviour, not bugs.
- Determinism is non-negotiable: same seed → identical match, byte-for-byte.
- Optimisations that change sim output (quantisation, option pre-filters, decision LOD) are gated by a **neutrality test** — a paired batch showing no `preserved` metric moves beyond its confidence interval — rather than being forbidden after calibration. They ship as disabled config flags from the start so adopting one later is a config change, not a refactor.
- The player array is always a fixed 22 entries with an `active` flag; partial worlds (scenario tests) deactivate players rather than shortening the array, so no system ever branches on roster size.
- **Comparison methodology is fixed up front, not improvised later.** Every A/B is a *paired* run — identical seed base before and after — over *separated* RNG streams, one per subsystem. Streams keep untouched systems bit-identical across a change; pairing cancels match-to-match variance in what remains. Together they are the primary defence against the core failure mode: mistaking a different match for a different outcome.
- ~24 outfield attributes plus ~6 goalkeeper-specific ones. Every attribute must map to a concrete parameter in a named sim system — no global fudge multipliers. An attribute with no consumer does not get added yet. Draft set:
  - *Physical (6):* top_speed, acceleration, agility, stamina, strength, jumping
  - *Technical (10):* first_touch, close_control, short_passing, long_passing, crossing, finishing, long_shots, heading, curve, weak_foot
  - *Defensive (2):* tackling, marking
  - *Mental (6):* composure, decisions, anticipation, off_ball, work_rate, aggression
  - *Goalkeeper (6):* reflexes, handling, reach, gk_positioning, distribution, command_of_area
  - The registry lives in item 1's data model (1.1) and is CI-checked: every attribute has a declared consuming mechanic, and every mechanic reading an attribute is listed against it. Unconsumed attributes are deleted, not parked.
- Animation is driven by simulated velocity/state. No root motion. Animation is never a dependency of the sim.
- Success is measured by batch statistics over headless matches, not by watching one match and forming an impression. Validation is tiered: cheap scenario trials while tuning, small smoke batches per commit, 500-match gate batches per layer sign-off, 5,000-match reference batches for rare events. Batch size is chosen by the resolving power the question needs.
- **Match length is 12 real minutes (720 s, 43,200 ticks), not 9.** Settled deliberately: 9 minutes forced ~2.3 passes per possession against a real ~4.3, i.e. football more direct than a counter-attack all match. 12 minutes needs only ~2.8× chance density and removes the need for any conversion inflation at all.
- Targets: ~3.2–3.8 goals/match, ~10–16 shots/match, ~45 possessions averaging 13–14 s, ~165 passes, ~3.7 passes per possession (real ~4.3). Per-shot and per-pass *rates* stay realistic; absolute counts compress.
  - **Resolved after measuring items 1–5.** These two targets cannot both hold with realistic per-shot rates: 10–16 shots at a real conversion of 0.09–0.12 is 1.0–1.9 goals, and the measured baseline was 8.4 shots at 0.125 conversion — 0.9 goals. The goal total wins. Conversion is inflated by an explicit named dial (`compression.conversion_inflation`, L2 9.1), which is the lever this plan originally rejected; it is taken off the rejected list because the three style levers that were meant to pay for the compression all live in items 6, 7 and 9 and do not exist yet. **Per-shot conversion and save % move from `preserved` to `targeted`** as a result (L2 9.2), and both are recorded in `plans/TRADE_REGISTER.md` with their magnitude. When items 6–9 deliver chance density through shape and directness, the dial comes back down and the item 3 bands are recovered — the isolation scenarios keep measuring the uninflated model in the meantime.

- Desktop (Linux primary).

## Plan

1. **Deterministic sim core & validation toolkit** — Fixed-tick loop decoupled from `_physics_process`, per-subsystem RNG streams and paired-run comparison, pure-data world state, tiered headless batch runner, event log schema, replay record/playback, scenario harness, and the metrics dashboard with per-layer target bands and statistical power checks. Everything else is untestable without this. `[expanded: L2]`

2. **Stubbed full-match vertical slice** — A complete 90-game-minute match using **outcome-first stubs**: the outcome is drawn from a calibrated distribution, then a physically plausible impulse is solved for and applied, so the ball is never teleported. Ball physics and the laws of the game are therefore real at tick zero; only judgement and execution quality are faked — movement is a spring toward a formation slot, duels are weighted coin flips. Includes a crude but total restart handler so no match can ever deadlock. Produces scorelines and event logs in week one. **Stubs are permanent**: every mechanic keeps both a stub and a real implementation behind a shared interface for the life of the project, selectable per run at *mechanic* granularity, because isolating one mechanic requires stubbing everything downstream of it. Mechanics declare their prerequisites, so nonsensical pinnings are rejected before a run rather than producing a confusing result. Costs ~10–15% ongoing per mechanic. **Exception: the free-ball rule holds even here** — stubs may apply an impulse to the ball but never set its position, and the ball has no stub at all. Ends by freezing a calibrated reference run that every later change is compared against. `[expanded: L2]`

3. **Physical layer** — Ball physics (rolling friction, bounce, drag, Magnus) and player locomotion (accel curve, ~8.5 m/s top speed, turning radius, backpedal penalty), then the contact kernel: impulse-based kick model with skill/pressure/body-orientation error, first touch as a damped receiving impulse, dribbling as a touch-cadence control loop where the player runs onto their own touch, heading, and GK hands. Gated by stride-phase strike windows, so players can only strike cleanly when a foot is planted — the main defence against a free ball turning matches into pinball. Consumes most of the technical and physical attributes. `[expanded: L2]`

4. **Contest & possession** — Interception geometry (can this player intersect that trajectory in time), shielding via body positioning, tackles as impulses applied to a free ball, shoulder duels, aerial duels, and the derived possession query. Loose-ball scrambles are the default state, not an edge case. Defines two cross-cutting primitives used by items 6 and 7: `Reach.time_to_point` (the most-called function in the sim) and the per-tick pressure field. `[expanded: L2]`

5. **Rules, referee & restarts** — Full out-of-play detection, goals, offside (pass-instant capture plus defensive line tracking), fouls with advantage, cards, and correct restart choreography for every dead-ball type. Upgrades the crude handler from item 2. `[expanded: L2]`

6. **Agent AI** — Off-ball behaviour (marking, tracking runners, pressing, cover and balance, runs in behind, creating angles, GK positioning and sweeping) and on-ball decision-making (enumerate and score shoot/dribble/pass/hold/clear using fast internal estimates of pass success and shot value derived from item 3's measured output). Agents act on an error-carrying belief rather than true world state, and their internal pass/shot estimates are fitted from item 3's own scenario output rather than hand-written. Consumes the mental attributes. Dominates the performance budget. `[expanded: L2]`

7. **Team shape & phases of play** — Formation as a soft positional field, line height, compactness, width, press triggers, and explicit phase logic for build-up, progression, final third, offensive transition, defensive transition. This is the main dial for making matches read as end-to-end rather than sped-up. Exposes the tactical knobs whose values item 9 owns; both teams run identical code with all asymmetry in parameters. `[expanded: L2]`

8. **Set pieces** — Corners, free kicks, throw-ins, penalties. Each a small choreographed mode. Collectively ~28% of the goal total, so item 9's final calibration cannot complete until this lands. `[expanded: L2]`

9. **Compression & entertainment tuning** — Stamina, momentum, scoreline-dependent tactics, substitutions, restart speed, and the explicit compression policy: which quantities are preserved as real (rates, ratios, speeds) versus allowed to compress (absolute counts) versus targeted directly (goals). Tuning here is for fun, not realism, and every departure is logged in a trade register. Owns the *values* of item 7's tactical knobs, so it is planned before items 6–7 are built. `[expanded: L2]`

10. **Presentation** — Broadcast camera, animation blending driven by sim velocity, crowd, scoreboard, replays reusing the item 1 replay system. Deliberately last and deliberately thin; touches nothing in the sim — except the broadcast camera, which is worth building early since it is the instrument every other item is judged with. `[expanded: L2]`

## Invariants

`INVARIANTS.md` collects the twelve architectural rules that must never be violated, each with its rationale and its failure mode. It exists because those rules are otherwise spread across ~110 sub-items in three files, and every one of them can be broken by a change that looks locally correct. Any agent or contributor working in `sim/` reads it at the start of every session.

## Planning depth

All ten items are expanded to L2; 1.7, 6 and 7 to L3. **Items 6 and 7 were deliberately held at L2** until items 3–5 were real, because their remaining questions — the shape-versus-opportunity weighting curve, the option set that produces football-looking play, commitment-window durations — have empirical answers that come from watching the simulation, not from planning. Items 1–5 landed and were measured over a 500-match gate batch (`runs/reference-item5/`), and 6 and 7 were expanded on 2026-08-18 against those measurements. The three questions above are answered concretely in L3 6.3, 6.5 and 7.6 — as starting values with a named sweep and a target, which is the most a plan can honestly claim about a number that has to be tuned.

## Open questions

- **GDScript throughput** is now a constraint to engineer around, not a decision to revisit — no Rust escape hatch. A 500-match gate batch is expected to land around 10 minutes on 8 cores, and the tiered loop is what keeps that off the critical path during tuning. Cost is trivial until item 6 (agent AI), so the budget is tracked from day one to keep regressions attributable. Optimisation levers are enumerated in 1.10.
- **Free-ball feel risk.** Genuinely free-rolling balls tend to look scrappier than EA FC, which cheats with soft ball attraction. Accepted deliberately. Primary mitigations are strike windows (3.4) and off-ball spacing (item 7), never re-gluing the ball. First honest test is the full-match checkpoint after dribbling goes real (3.10).
- Attribute scale and distribution: 1–20 like FM, 0–99 like FIFA, or normalised floats internally with a display mapping?
- Do teams need distinct tactical identities, or is one shared AI with tuned parameters enough for v1?
- Art/asset pipeline: placeholder capsules throughout, or does a rigged model arrive earlier?
- Commentary / audio: in scope at all?

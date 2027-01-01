# Changelog

## Unreleased

- Lock ash 3.43.2 and mint 1.12.2 for this repository's own builds, past their published advisories. The
  requirements in `mix.exs` are unchanged: a host takes the fixes in its own lock.
- `press`: a step that presses an act a page pins (an `act` of an `AshA2ui` surface's `pinned_acts`), by its name in the surface's manifest, with `on:` the binding whose record it runs on when that is not the page's own, `confirm: true` for an act that asks for confirmation, and `values:` for the prompt it opens. It is checked when the module compiles (the act is pinned, `confirm` is what it asks for, each value names a prompt field and casts, each required field has one) and by the start-of-run check against the catalog the run renders. `ui({:press, act})` names its button text in narration. `AshJourneys.Index.references/1` lists each act pressed (`pinned_acts`) and the state-machine edges its action takes, a tour anchors the step on the act's button, and a run's `interactions` name the act (`"act"`).
- `expect refused: true`: the step was turned down, nothing was written. It stands alone in its `expect`.
- Both are additive: a journey that uses neither has the IR, and so the hash, it had, and an approved run still proves it. ash_a2ui is locked at its current `main` and scoped_env at `v0.3.0` (ash_a2ui needs it); the full suite passes on both.

- `AshJourneys.Coverage.report/3`: which of a host's surfaces no journey names. Given the declared journeys (`AshJourneys.Lock.declared/0`) and the surface ids the host offers, it reports each surface a non-pending journey names (with the journeys), the ones none names, and the exempt ones with their reasons. A surface the host chooses not to cover goes in `exempt:` with its reason, which is the only way a surface with no journey passes; an exemption for a surface a journey names now (`stale`) or for an id the host does not list (`unknown`) is reported, and `ok?/1` is false for either. A journey of any purpose counts, a pending one never does.
- Configuration is read through `ScopedEnv.get_env/3` ([scoped_env](https://github.com/lukegalea/scoped_env)), and `JOURNEYS_RUN_ID` through `ScopedEnv.os_env/2`. Outside a test build these are `Application.get_env/3` and `System.get_env/2`. A host whose test build sets `config :scoped_env, process_overrides?: true` can set `:journeys`, `:root`, `:evidence_sink`, `:figure_store` or any other runtime key for one test with `ScopedEnv.Test.put_env(:ash_journeys, key, value)`, so that test can run async. A manual still reads `:journeys` when it compiles (`Application.compile_env/3`), which no override reaches.
- The default figure tolerance an empty lock starts with is recalibrated from
  `{pixels: 32, channel_delta: 64}` to `{pixels: 192, channel_delta: 4}`. The channel
  bound is the one that keeps changes out — any change a reader can see (a one-pixel
  layout shift, swapped text, a colour that moved) throws some antialiased pixel far
  past 4/255, whatever its pixel count, where 64/255 could admit a real recolour of a
  small mark — and the pixel count is room for the browser rasterizer's own jitter,
  which a host app's page measures at 81 pixels, every channel off by at most
  3, in one 31×72 box, per browser session. A lock that records its own tolerance
  keeps it; a project adopts the new one by editing `tolerance` in its
  `journeys.lock.json` (`approve` preserves what the lock records).
- Proving a run decodes each distinct figure file once per node (`AshJourneys.Raster.measure/1`)
  instead of on every proof. The file is still read and hashed each time, and what is kept is
  found by that hash, so a file that changed is decoded again and a proof refuses what it refused.
- A read of `AshJourneys.JourneyGuide` proves only the guides it returns. It proved every configured
  journey, decoding each figure, and then applied the query. Now the parts of the filter on `id`,
  `locale`, `kind` and `surfaces` (a policy's, usually) apply first, and a read with a limit stops
  when it is met. Every read gives the same guides as before. One error changes: `:get` of a journey
  that is no guide (its purposes leave out `:docs`, or it is pending) says why only to a reader
  whose policy admits its id; any other is told it is not found, as for an id that does not exist.
- `mix ash_journeys.drift --check` and `AshJourneys.Drift.problems/2`: every way one recorded run
  differs from what the lock approves — a journey or locale the run recorded that nothing approves,
  an entry whose declaration the run no longer proves, a figure whose raster changed beyond the
  lock's tolerance (or one the run captured that the entry does not approve, or one only the
  approved run has), and an approved journey and locale the run did not record. With `--check` the
  task fails a build with the list; the line that says how to re-approve stays with the host
  (`--recipe`), defaulting to one naming `mix ash_journeys.approve`. A journey a host proves
  outside the CI browser walk is expected to be missing from the run and is never reported as not
  run.
- A lock's browser pin can now be scoped per journey: `config :ash_journeys, outside_the_ci_walk:`
  names journeys a host proves outside the CI browser walk (a headless walk in `mix test`, say).
  `AshJourneys.Approval.approve/4` takes a run of such a journey on whatever build it used and its
  lock entry records it, and `AshJourneys.Lock.verify/6` never reads its entry stale for the build,
  so a mixed walk — browser journeys and headless ones — passes `mix ash_journeys.lock --check`
  once each journey is approved from its own transport. Journeys not named there are unaffected:
  the pin still applies to them, and the first approval into an empty lock still pins the build.
- `mix ash_journeys.approve` can record what it approved (`AshJourneys.Publish`): with
  `config :ash_journeys, evidence_sink:` and/or `figure_store:` set, the sink records each approved
  and kept run (`AshJourneys.EvidenceSink`), and the store archives each approved run's figures by
  digest, read from what was published (`AshJourneys.FigureStore`). A run a sink already holds
  counts as recorded, so approving an unchanged run again passes; a recording that fails fails the
  task after the approval, leaving the published files and the lock in place for a safe rerun.
  Directory-backed implementations ship in the package
  (`AshJourneys.EvidenceSink.Directory`, `AshJourneys.FigureStore.Directory`), writing under
  `config :ash_journeys, evidence_root:` (by default `priv/journeys/evidence/`). With neither key
  set nothing is recorded. An approval's results now also carry each candidate's manifest and its
  directory in the run.
- A run manifest's step records `retries`: each time the runner tried again inside the step (a
  navigation made again after a network error, a page reloaded because its app did not boot). A step
  with any is flaky: `AshJourneys.RunEvidence` classes it `:flaky` (or `:retried` when it failed), the
  run is not evidence, and approval refuses it.
- A step that failed or errored records `failure`: a screenshot beside the manifest, the whole page's
  accessibility snapshot and its path, each an `AshJourneys.Manifest.Measurement`. A measurement may be
  a `file` (`Measurement.file/2`: a name and its SHA-256), and may be unmeasured for `no_page`.
- A surface's A2UI manifest of any version but 3, or with no version, is refused, naming the surface
  and the version it has (`AshJourneys.SurfaceLookup.checked/2`), instead of failing on a missing key.
  A host on an ash_a2ui that emits version 2 must move to one that emits version 3.
- DOM anchor manifests have a format 2, whose anchors may carry a `scope`: the test id of the element
  an anchor is inside, or a chain of them. Anchors with different scopes may share an id; a journey
  names one as `"scope/id"`, and a shared id named alone is a compile error listing the names. The
  locator `AshJourneys.Anchors.Dom` returns carries the scope. Format 1 manifests are still read, and
  no journey's IR or hash changes.
- A journey module can walk more than one app: `use AshJourneys.Journeys, apps: [...], default_app: ...`,
  and `step …, in: :app`. The IR records a step's app only when it is not the default app, so every
  journey on one app keeps its IR and hash.
- `AshJourneys.AnchorProvider`: each app names the provider that says which step kinds it supports
  and checks what its steps name. `AshJourneys.Anchors.A2ui` holds the checks journeys made before;
  `AshJourneys.Anchors.Dom` reads a JSON manifest of DOM anchors (schema in
  `priv/schemas/dom-anchors.schema.json`) and resolves accessible names per locale.
- DOM step kinds: `click`, `fill anchor, with:`, `select anchor, option:`, `expect text:` and
  `expect row:`. A CSS selector where an anchor id belongs is a compile error.
- `await visible: {kind, binding}, within: ms`, answered by the host's `AshJourneys.Probe`; the wait is
  measured, and a timeout errors the step.
- `expect request:` names a GraphQL operation or an HTTP route a step must have made.
- `open surface, param: binding` names the bound records a surface's address takes.
- `AshJourneys.Persona.sign_in/3` (optional) signs a persona in to each app it walks.
- Run manifests record each step's `awaits` and `requests`, and the run's `har` file; approval asks for
  each await and expected request to be recorded.
- Approval reads each expected request's answer from the manifest: a request recorded with no answer,
  or answered 400 or more, does not measure the step, whatever the runner said of it. A runner that
  raises on such an answer, as `ash_browser_tests` does, records no different run.
- A recorded request may carry the `trace_id` it was sent with and the `server` span (`trace_id`,
  `span_id`) the app's backend recorded for it.

# Changelog

## Unreleased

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

# AshJourneys

Declarative user journeys for Ash. Early: the API will change.

A journey is a typed, versioned claim about how one persona reaches one goal. Its
steps are written as references to things the application already declares, such
as surface ids, Ash actions and A2UI table and row-action ids. They are never
prose matched by regular expressions or CSS selectors. A rename then fails the
build instead of leaving the documentation out of date.

The compiled journey is the one source for several outputs:

| Output | Where it comes from |
|---|---|
| A real-browser test that walks the journey and asserts the trace of each step | `ash_browser_tests` (test-only) |
| A sealed run manifest: commit, steps, outcomes, figure hashes | this package, recorded by the host |
| How-to and tutorial pages, per locale | this package, from approved runs |
| In-app help and agent answers | this package, read by the host |
| A coverage ledger: every screen is documented, or waived with a reason | `ash_browser_tests` |

## The rule

**A projection may show only what a passing run of the same journey version
recorded.** A run writes candidate figures. `mix ash_journeys.approve` commits
them with their hashes to a lock file, and `mix ash_journeys.lock --check` fails
when a journey is newer than its approved run: its declaration, the browser build
the lock pins, or the text and labels it resolves to.

## A journey

```elixir
defmodule MyApp.Journeys.Offboarding do
  use AshJourneys.Journeys,
    surfaces: MyApp.Journeys.Surfaces,   # AshJourneys.SurfaceRegistry
    personas: MyApp.Journeys.Personas,   # AshJourneys.Persona
    world: MyApp.Journeys.World          # AshJourneys.World

  journey :revoke_a_leavers_access do
    version 1
    kind :how_to
    title "Revoke a leaver's access"
    goal "Their sign-in stops working."
    outcome "Their access is revoked."
    locales [:en, :fr]
    metadata controls: ["AC-2"]          # opaque: only the host reads it

    persona :admin, :tenant_admin
    persona :leaver, :member

    world packs: [:offboarding],
          bind: [leaver: {:user, :leaver}],
          clock: ~U[2026-03-02 09:00:00Z],
          timestamps: [leaver: [created_on: {30, :minute}]]

    step :find_the_person, as: :admin do
      open :users
      say "Open %{surface} and find the person who is leaving.", surface: ui(:users)

      figure :people,
        frame: {:table, "table"},
        highlight: {:row, :leaver},
        mask: [{:as_of, width: "6rem"}]
    end

    step :deactivate, as: :admin do
      row_action "table.deactivate", on: :leaver, confirm: true
      figure :confirm, frame: :dialog
      say "Choose %{action} and confirm.", action: ui({:row_action, "table.deactivate"})
      note :warning, "The next thing they do in the app sends them to sign in."
      expect trace: [:handle_event, {:ash_action, :deactivate}], one_correlation: true, audit: true
      expect record: {:leaver, lifecycle_status: :inactive}
    end
  end
end
```

Steps can also create and edit records, walk a stepped form, find a row and check
what a page shows, all by manifest ids:

```elixir
step :create, as: :admin do
  open :teams
  fill "form.create", name: "Platform", code: "PLT"
  say "Fill in %{name} on the %{step} step.",
    name: ui({:field, "form.create", :name}),
    step: ui({:step, "form.create", "basics"})
  figure :basics, frame: {:form, "form.create"}
  next_step "form.create"
  submit "form.create", as: :team          # binds the created record
end

step :rename, as: :admin do
  search "teams", "Plat"
  open_row "teams", on: :team              # the edit form edits this row
  fill "form.update", name: "Core platform"
  next_step "form.update"
  submit "form.update"
  say "Change %{name} in %{section} and save.",
    name: ui({:field, "form.update", :name}),
    section: ui({:section, "all"})
  expect shows: [{:section, "all"}, {:field, "all", :name}],
         record: {:team, name: "Core platform"}
end
```

A step can also act through one of the surface's anchors (`AshA2ui.Manifest`'s
`anchors`): pick a tab or a card, sort a column, turn a page, reveal the rest of a
cell's values, open a row through its primary action, and go back in the
browser's history to the list as it was left:

```elixir
step :browse, as: :admin do
  open :assets
  tab "assets.tab.archived"                # a preset the page draws as a tab
  select_card "assets.card.open"           # a card that sets the query's filters
  sort "assets.sort.name", :desc
  page "assets.page", :next
  reveal "assets.reveal.site", on: :lamp   # "+N more" in the bound record's row
  primary_action "assets.primary_action", on: :lamp
  back to: :assets, anchor: "assets.history"
  say "Find the asset, open it, and go back to the list."
end
```

Each compiles only against an anchor of its kind on the surface the persona is on
(for `back`, on the surface it goes back to); an unknown anchor, or one of another
kind, is an error naming both. `AshJourneys.Dsl.anchored_kinds/0` maps each step
kind to the anchor kind it needs. The start-of-run check confirms the catalog the
run renders draws each one (the basic catalog draws no sort, page or reveal).

A step can also say where a business process stands. With `processes:` naming
the host's `AshJourneys.ProcessRegistry` (process key to BPMN XML), `expect task:`
names a user task and whether the process instance whose subject is a bound record
is waiting at it or has completed it:

```elixir
step :deactivate, as: :admin do
  row_action "people.deactivate", on: :leaver
  say "Choose %{action}.", action: ui({:row_action, "people.deactivate"})
  expect task: {"accounts.offboard", "Review", :waiting}, subject: :leaver
end
```

The verifiers check, when the module compiles:

- every surface id against the host's surface registry;
- every row-action and table id against the `AshA2ui.Manifest` of the surface the
  step's persona is on (ash_a2ui is an optional dependency). The manifest must be
  version 3; any other version is refused with an error naming the surface and the
  version it has;
- every form, field, wizard step, table, section, primary action and anchor a
  step uses or names against that manifest, and every `fill` value cast against the input of
  the form's Ash action, naming the input and its type when it does not cast;
- every traced Ash action against the resource the row action or submitted form
  runs on;
- every `expect task:` against the process the registry gives, compiled by
  ash_bpmn (an optional dependency; naming a task without it is an error): the
  process exists and the task is one of its user tasks, not a service task;
- that steps name declared personas and bound records, every step has narration,
  placeholders match their `ui/1` bindings, a `:dialog` frame follows a row action
  declared `confirm: true`, and every mask has a fixed-width box.

Errors carry the location of the declaration and fail
`mix compile --warnings-as-errors`. What only a rendered surface can confirm, such
as whether a row action really asks for confirmation on the catalog a run uses, is
checked by `AshJourneys.Preflight.check/3` before a run starts. So are whether that
catalog draws the sections and primary actions a journey names, and whether each
persona walks its forms in order: a stepped form's fields filled on their own step,
submitted on its last step, a create form's required fields filled, and an edit
form used only after `open_row` on its table.

Once the world is seeded, `AshJourneys.Preflight.check_world/4` checks the
state-machine transitions a journey takes (ash_state_machine is an optional
dependency). Each row action or form submit whose Ash action is a transition must be
allowed from the state its record is in: a world binding starts in the state the
seed gave it, a record a create form binds starts in one of the machine's initial
states, and each transition moves the record on. A run whose seeded record cannot
take a transition fails before its first step, naming the transition and the state;
a record whose state is unknown fails the check too.

`AshJourneys.Info.ir/2` gives a journey as JSON data, and `AshJourneys.Info.hash/2`
the SHA-256 of its RFC 8785 canonical JSON. The same declaration gives the same
hash however it is spelled; any change gives a different one.

## Purposes

A journey says what it is for with `purpose`, one or more of:

| Purpose | What it means |
|---|---|
| `:docs` | It documents the application: it needs a `kind` and narration on every step, its runs are approved into the lock, and it is published (guides, tours, help articles, manuals, exported pages). |
| `:acceptance` | Its runs are evidence that the application meets its acceptance criteria. Another package reads the purpose from the IR. |
| `:regression` | It runs to catch breakage. |

```elixir
journey :check_a_removal do
  version 1
  purpose [:acceptance, :regression]   # no kind, no narration needed
  title "Check a removal"
  goal "They are gone."
  outcome "They no longer appear."
  locales [:en]
  ...
end
```

The default is `[:docs]`, so a journey that declares no purpose is a documentation
journey, as every journey was before purposes existed. The default is left out of
the IR, so its IR, and its hash, are byte for byte what they were. Any other set is
in the IR as `"purpose"`, strings in the order docs, acceptance, regression
(`AshJourneys.Purpose`); a kind is in the IR only when the journey names one. An
unknown purpose, an empty list and a purpose given twice are compile errors that
say which.

A journey whose purposes do not include `:docs` is never approved or published:

- `mix ash_journeys.approve` refuses its run, with the reason;
- `AshJourneys.Lock.verify/6` refuses it as `:not_docs`, whatever the lock says, so
  the guide (`Index.status/5`, `Index.guide/5`), tours and help articles refuse it
  too;
- `mix ash_journeys.lock` reports it once as `not docs` and passes; a lock entry
  left for it is `orphaned`;
- `mix ash_journeys.export` gives it no page, and names it with the reason;
- a manual that holds it does not compile, and `Manual.content/5` refuses it;
- the guide resource's `:read` and `:for_surface`, and `Index.for_surface/2`, leave it
  out, and `:get` of it fails with the reason.

A journey for every purpose (`[:docs, :acceptance, :regression]`) is published
exactly as a documentation journey is.

## Pending journeys

A story may need more journeys than the application can run today: some name a
screen anchor, a table or a world record that does not exist yet. Declare such a
journey `pending`, with the reason, instead of commenting its steps out:

```elixir
journey :restore_an_archived_record do
  version 1
  kind :how_to
  pending "needs archived records in the demo world"
  ...
end
```

A pending journey is compiled and verified. A reference the host does not declare
yet is one of its **blockers** instead of an error:

- a surface id that is not in the host's `AshJourneys.SurfaceRegistry`;
- a row action, table, form, section, field (of a form or a section), wizard step,
  table primary action or anchor id that is not in the `AshA2ui.Manifest` its
  surface declares;
- a record the world binds that the world says it cannot supply. A world says so
  with the optional `c:AshJourneys.World.supplies?/1`; for a journey that is not
  pending, a binding it refuses is a compile error at the `world`.

Everything else fails exactly as it does for any journey: an unknown step kind, a
misspelt persona or binding, a malformed option, a blank reason, missing narration
on a documentation journey, an anchor of another kind than the step needs, a `fill`
value that does not cast, a trace naming an action the resource does not have, a
process task. Read the blockers as plain data:

```elixir
AshJourneys.Info.blockers(MyApp.Journeys, :restore_an_archived_record)
#=> [%{kind: :anchor, id: "records.tab.archived", surface: :records,
#      step: :find_it, message: ~s(tab "records.tab.archived": surface :records has no …)}]
```

Once nothing blocks it, a pending journey fails verification (and so
`mix compile --warnings-as-errors`) with ``journey :restore_an_archived_record is
ready to run: remove `pending` ``, so nothing stays pending by oversight. Every
blocker is known when the module compiles, so this needs no browser.

A pending journey is never run, approved or published (`AshJourneys.Pending`):

- a runner skips it, saying why and naming its blockers;
- `mix ash_journeys.approve` refuses its run, and
  `AshJourneys.Approval.steps_problems/4` (an operated run's judgement) gives only
  the refusal;
- `AshJourneys.Lock.verify/6` refuses it as `:pending`; `mix ash_journeys.lock`
  reports it once as `pending` and passes, and its old lock entries are neither
  checked nor orphaned;
- the export, the guide reads, `Index.for_surface/2`, tours and help articles leave
  it out or refuse it with the reason, and a manual that holds it does not compile.

Its reason is in the IR as `"pending"`, and so in its hash; a journey that is not
pending has no `"pending"`, so its hash is what it was before `pending` existed. No
evidence ever names a pending hash, and removing `pending` gives the hash a run
must then prove.

## More than one app

A journey can walk more than one application in one browser context: an A2UI
app and a second app whose pages are plain DOM, say. `apps:` names each app,
the registry of its surfaces and its anchor provider (`AshJourneys.AnchorProvider`),
and a step says which app it walks with `in:`:

```elixir
use AshJourneys.Journeys,
  apps: [
    main: [surfaces: MyApp.Journeys.Surfaces],
    second: [
      surfaces: MyApp.Journeys.SecondSurfaces,
      anchors: {AshJourneys.Anchors.Dom,
                manifest: "priv/journeys/second_anchors.json",
                translate: {MyApp.Journeys.SecondNames, :name}}
    ]
  ],
  default_app: :main,
  personas: MyApp.Journeys.Personas,
  world: MyApp.Journeys.World,
  probe: MyApp.Journeys.Probe

journey :an_edit_in_the_second_app_is_seen_in_the_main_one do
  version 1
  purpose [:acceptance]
  ...
  persona :admin, :tenant_admin
  world bind: [item: {:item, :lamp}]

  step :edit, as: :admin, in: :second do
    open :item, item: :item
    fill "item.title", with: "Renewed"
    select "item.status", option: "done"
    click "item.save"
    expect request: {:graphql, "UpdateItem", :mutation},
           text: {"item.title", "Renewed"}
  end

  step :seen, as: :admin do
    await visible: {:item, :item}, within: 5_000
    open :items
    expect lands_on: :items
  end
end
```

- **Apps.** An app's `anchors` defaults to `AshJourneys.Anchors.A2ui`, which holds
  every check journeys made before apps existed. `surfaces: registry` is one app
  with that provider. A step walks the default app unless it says `in:`; the IR
  records `"app"` only for a step on another app, so every journey on one app
  keeps its hash.
- **Step kinds per app.** Each provider lists the step kinds its app supports. A
  `click` on an A2UI app, or a `row_action` on a DOM app, fails compilation,
  naming the app and the kinds it has.
- **DOM anchors are ids, never selectors.** `AshJourneys.Anchors.Dom` reads a JSON
  manifest when the module compiles (an external resource, so editing it
  recompiles the module). Its schema is `priv/schemas/dom-anchors.schema.json`. An
  anchor is a `data-testid`, or an ARIA role and a translation key whose
  accessible name the provider resolves per locale (`translate:` or `gettext:`,
  else the manifest's `names`), so a French run walks the same journey. `click`,
  `fill … with:`, `select … option:`, `expect text:` and `expect row:` name
  anchors; a CSS selector is a compile error, even in a pending journey, and an
  anchor the manifest does not declare is one of a pending journey's blockers.
- **Scoped anchors.** A page may repeat a test id, such as a Clear all button in
  two sections. Format 2 of the manifest gives an anchor a `scope`: the test id of
  the element it is inside, or a list of them, outermost first. Anchors with
  different scopes may share an id, and a journey names one by scope and id:
  `click "items-filters/clear-all"`. A shared id named alone fails compilation,
  listing the names that tell its anchors apart; it never means the first one.
  The provider's locator carries the scope, so a runner looks for the anchor only
  inside it. A format 1 manifest is still read.
- **`await`** is a bounded wait for a cause, not for the screen: the host's
  `AshJourneys.Probe` says whether the bound record is visible to the step's app
  yet, and `AshJourneys.Probe.await/7` asks it until it is, or `within`
  milliseconds pass. The wait is recorded as a measurement. A timeout errors the
  step, naming where the record stalled; it is never a pass.
- **`expect request:`** names a request the step must have made: a GraphQL
  operation by name and type, or an HTTP method and route with ids as `:id`. A
  runner records the requests each step made to an app's API (method, route or
  operation, status, timing) in the step's `requests`, and approval asks that
  every expected one was recorded.
- **Sign-in per app.** A persona has one browser context across every app. A
  runner calls the optional `c:AshJourneys.Persona.sign_in/3` once per app the
  persona's steps walk; the accounts it signs in to are provisioned with the
  seeded world, once, not per run.

Projections that read A2UI manifests (the start-of-run check, tours, the in-app
help index) read only the steps on apps drawn with A2UI, and a pending journey
on any app is never run, approved or published.

## Runs, approval and the lock

A runner (`ash_browser_tests`) walks a journey and writes a candidate for each
journey and locale under `tmp/journeys/runs/<run-id>/<journey>/<locale>/`: the
figures, and a run manifest (`AshJourneys.Manifest`). The manifest records the
commit, the journey's version and declaration hash, the locale, the environment
class (`:test`, `:staging` or `:operated`), the browser's name, version and
executable, the framing profile, the retries, and every text the journey's pages
show as the run resolved it in its locale (`AshJourneys.L10n.texts/3`): the
translated title, goal, outcome and narration, and each `ui/1` label. For each
step it records the
status, the persona it ran as, its attempts, its span cursor window, its
correlation id and span ids, and each figure's file hash, raster hash, settled
state and highlight box. Where the step declares them, it also records the record
each `submit … as:` bound (`bound`), each process task it found (`tasks`), and each
section and field it checked the page shows (`shown`). Approval refuses a step that
declares one of these and did not record it, so a runner that skips a check cannot
pass the step. A runner that checks tours (`AshJourneys.Tour`) inside the run also
records, for each step, whether that step's part of the tour was played on the page
and pointed at the element the step acted on (`tour_checked`). A run that does not
check tours writes no such key.

A step that did not pass records what the page showed when it stopped
(`failure`): a screenshot written beside the manifest, the whole page's
accessibility snapshot and its path, each measured or unmeasured with its reason
(`no_page` when there was no page to read), in every run. A step inside which
the runner had to try again (a navigation made again after a network error, a
page reloaded because its app did not boot) records each retry (`retries`), and
is flaky whatever its status.

Name the modules that declare journeys:

```elixir
config :ash_journeys, journeys: [MyApp.Journeys.Offboarding]
```

`AshJourneys.Lock.declared/0` reads that list outside the tasks, for a host that
checks a reference to a journey (in a control file, say).

Then:

| Task | What it does |
|---|---|
| `mix ash_journeys.impact <run-id>` | Says whether the run is approvable, with every reason it is not, and how each figure compares with the approved one. Writes each changed figure beside its approved version, with the differing pixels marked, to `tmp/journeys/impact/<run-id>/`. |
| `mix ash_journeys.approve <run-id>` | Copies the run's manifests and figures, byte for byte, to `priv/journeys/<locale>/<journey>/` and records their hashes, and the CI job the run came from, in `priv/journeys/journeys.lock.json`. |
| `mix ash_journeys.lock --check` | Fails when a journey's approved run no longer proves it (`AshJourneys.Lock.verify/6`): the declaration changed, the lock pins another build, an approved file or the lock entry is not what approval wrote, or a text or label resolves differently than the run recorded. An unapproved journey, or one whose approved run has no recorded CI job, is reported and passes, and proves nothing. Without `--check` it only reports. |
| `mix ash_journeys.drift --check` | Compares the run named by `JOURNEYS_RUN_ID` with every approved run the lock records (`AshJourneys.Drift.problems/2`): a locale the run recorded that nothing approves, an entry whose declaration the run no longer proves, a figure whose raster changed beyond the tolerance, and an approved locale the run did not record. With no difference it says so; with `--check` it fails the build on any difference, printing the host's re-approval recipe (`--recipe`). |

A run is approved only from CI. The host's workflow sets `JOURNEYS_RUN_ID` to
`ci-<CI run id>` in the job that walks the journeys and uploads `tmp/journeys/runs/`
as an artifact; you download it (`gh run download <CI run id>`) and approve
`ci-<CI run id>`. `approve` looks the job up in GitHub Actions with `gh api`, for
the repository of the current directory, by the name the host gives it:

```elixir
config :ash_journeys, ci_job: "Journeys"
```

The job must have concluded `success` on its first attempt, and the commit the
run's manifests record must have the tree the CI run tested. The run's other jobs,
and its overall conclusion, do not count: a cancelled sibling job or a cancelled run
is fine, and a job that was run again is not. The lock records, for each approved
run, the CI run id, the job's name and id, its conclusion and attempt, and that
tree (`AshJourneys.CiJob`). It records the tree because a squash merge rewrites
commits and keeps trees: compare an approved run with a branch by tree, never by
whether its commit is reachable. A lock written before it recorded the CI job
(format 1) still reads, with each of its runs "CI provenance unrecorded": reported
by `lock`, and proven nowhere, until a run from CI is approved again.

`approve` refuses the whole run, and writes nothing, when any part of it is not
approvable:

- its id is not `ci-<CI run id>`, its CI job could not be read, did not conclude
  `success`, or concluded on a later attempt than the first, or its manifests
  record a commit whose tree is not the one the CI run tested;
- a manifest is missing or does not read;
- the run failed or errored, or any step needed a retry: only a pass on the first
  attempt counts;
- a declared step was not recorded, did not pass, ran as another persona, or was
  not measured (no cursor window, or a trace expected and none recorded);
- a declared figure was not captured, was captured before the page settled, has no
  raster hash, or has a file whose bytes or pixels do not match its manifest;
- the run is of another declaration than the current one;
- a text it recorded is not what the journey resolves to now, so no page would
  name a label its figures do not show;
- in a locale other than Gettext's default locale (the one the msgids are written
  in), a prose text it recorded (title, goal, outcome, a `say` or `note`) is what
  the default locale says there, around the labels the run showed, or every `ui/1`
  label is the default locale's: a missing catalog or locale mapping would
  otherwise publish a translated page in the source language. A text the run did
  not record, or a default-locale text that does not resolve, is a refusal too;
- the run is from a browser build other than the one the lock pins. The first
  approval pins the build it ran on; moving the pin is an edit to the lock.
  The pin is the CI walk's, so a journey the host proves outside it is exempt:
  name it in `config :ash_journeys, outside_the_ci_walk:` and `approve` takes
  its run on whatever build it used, recording that build in its lock entry,
  and `lock --check` never reads it stale for the build. This is how a mixed
  walk works: journeys approved from the CI browser job beside a journey whose
  steps are hooks the browser runner has no equivalent for, proved by a
  headless walk in `mix test`.

Figures are compared by their raster: the decoded pixels as 8-bit RGBA, hashed with
their width and height (`AshJourneys.Raster`). A browser update can change a PNG's
bytes without changing its pixels. Within the lock's tolerance (at first at most 192
pixels, none off by more than 4 in any channel), a differing raster counts as
unchanged. The two bounds have separate jobs: the channel bound is what keeps any
change a reader can see out, since a layout shift, swapped text or a colour that
moved throws some antialiased pixel far past 4/255 however few pixels it covers;
the pixel count is the room the browser's own raster jitter needs, a rounded chip's
cap drawn half a shade differently per session. The tolerance only decides whether
a figure changed for review. Every hash the lock and the manifests record is exact.
When an approved run already proves the same declaration on the same build, with
every figure unchanged in that sense, `approve` keeps it as it is, so re-shooting
an unchanged journey changes no committed file.

## Evidence capture and kept runs

A runner may also capture evidence of each step, for an acceptance check that
reads runs after the fact. Every key it adds is optional, written only by a run
that captures, and absent from every manifest written before, so an approved
manifest reads, and hashes, exactly as it did.

A capturing run records `capture` (what it captured), `tree` (the full commit
SHA, the git tree SHA and whether the checkout was clean) and, when the host names
one, `stack`. Each step it ran records `snapshot` (the page's path, the
accessibility snapshot of the step's surface region, and the A2UI data model the
renderer held for it), `interactions` (each one attempted, by its index in the
step's IR `body`, with its target under the IR's own key and the record it acted
on), `expectations` (each `expect`, `shows` and `task` node: passed, failed or not
run) and `audit` (the audit rows the host proved each action by). Each figure
records `a11y`, the accessibility snapshot of its frame.

Every captured value is an `AshJourneys.Manifest.Measurement`: measured, or
unmeasured with a reason. Absent, unmeasured and empty are never confused:
`Measurement.presence/1` tells them apart. A measured value is redacted of
token-shaped values before it is written, and is at most `Measurement.max_bytes/0`
bytes; a larger one is unmeasured (`too_large`), never cut. A manifest with a
measured value over the bound, or with a token-shaped value left in one, does not
read. An `:operated` run captures nothing.

`AshJourneys.RunEvidence.classify/1` says whether a run is evidence and why not:
only a first attempt (no retry, no step with more than one attempt or a retry
inside it) from a known, clean tree that captured is. A step that passed on a
later attempt, or after a retry inside it, is `:flaky`, with its attempt and its
retries, and is never in `evidence_steps/1`. A host keeps every run,
evidence or not, in an `AshJourneys.RunStore`: one record per run id, journey,
locale and attempt, a second refused, the manifest and figures stored as
immutable versions and read back by digest. Approval for documentation is not
changed by any of this; the runner or CI feeds the store
(`c:AshJourneys.RunStore.put/2`), approval never does.

### Recording evidence and figures

`mix ash_journeys.approve` can also record what it approved. Configure the sink
and the store a host implements:

```elixir
config :ash_journeys, evidence_sink: MyApp.Evidence,
                      figure_store: MyApp.Figures
```

`AshJourneys.Publish` then runs after every approval. The sink records each run
the approval accepted, approved or kept, with the manifest it accepted, the
journey's IR, the run's outcome and `AshJourneys.RunEvidence.classify/1`'s
verdict. The store archives each approved run's figures, reading their bytes
from `priv/journeys/`, never from the run's candidate directory, so it hashes
exactly what the lock records. A kept run records evidence but archives
nothing: the approved run's figures are already in the store. A sink that
already holds a run answers `{:error, {:already_recorded, _}}`, which counts as
recorded, so approving an unchanged run again passes; sinks and stores must be
idempotent, and never rewrite stored bytes. Never record evidence from a run
approval did not accept, and never archive figures from anything but the
approved directory. When recording fails, the approval is not rolled back: the
task fails, the published files and the lock stay, and running it again is safe.

This package ships directory-backed defaults,
`AshJourneys.EvidenceSink.Directory` and `AshJourneys.FigureStore.Directory`.
Both write under `config :ash_journeys, evidence_root:` (by default
`priv/journeys/evidence/`): the sink at
`runs/<journey>/<locale>/<manifest sha256>/`, holding the manifest's exact
bytes beside an `evidence.json` that records `RunEvidence.classify/1`'s
verdict, the run's outcome and the manifest format; the store at
`figures/<file sha256>`. The sink records the verdict whatever it is: a run
that is not evidence is recorded too, with `evidence?: false` and its reasons
in `evidence.json` — kept for diagnosis, and a consumer reads only what is
marked `evidence?: true` as evidence. Already-recorded runs and figures are
never written again. Without the sink and the store configured, approval
records nothing, exactly as before.

## Operated runs

An `:operated` run walks a journey against a deployment we operate, as it runs,
instead of a seeded world. The deployment, not the runner, decides whether it
counts: a runner against a live deployment cannot read that deployment's spans, and
nothing it reports changes a verdict.

The runner records the manifest and no figures (`AshJourneys.Manifest` refuses an
`:operated` manifest with figures). The correlation ids and span ids it records are
diagnosis. Its `started_at` and `finished_at` are informational on any run.

The host proves the run from what the deployment recorded itself, and then judges
it with `AshJourneys.Approval.steps_problems/4`:

```elixir
manifest = %{manifest | started_at: began_at, finished_at: finished_at}

Approval.steps_problems(manifest, ir, :none,
  proof: [{"find_the_person", "corr-a"}, {"deactivate", "corr-b"}]
)
```

What the host must prove, and what the check refuses without it:

- the run's clock: `started_at` and `finished_at` from the deployment's own clock,
  with the run finishing after it starts;
- each step that expects a trace: a proof entry `{step, correlation_id}` naming the
  correlation id the deployment found for it, for example from the audit rows the
  step's persona wrote in the run's tenant between start and finish, for the action
  and record the step names. A traced step with no proof entry is not measured;
- the proof names only steps the run recorded, each once, in the order the run
  recorded them, and no two steps share a correlation id.

Every other step check holds as for any run: each declared step recorded in order,
as its persona, and passed on its first attempt. No step is asked for a cursor
window, which is over the run's own spans: a runner against a deployment reads
none. A step that expects a process task (`expect task:`) is measured by the
`tasks` the manifest records, and a runner against a deployment records none, so
the host records what the deployment found before it judges the run. A proof is
taken only for an `:operated` run, and an `:operated` run is judged only with one:
without `proof:`, each step that expects a trace is unmeasured. An `:operated`
manifest without `started_at` and `finished_at` does not read. Finding the audit rows, and deciding what a
passing operated run is evidence of, are the host's.

## Documentation pages and translation

Journeys' titles and narration are gettext msgids in a `journeys` domain, and the
labels `ui/1` interpolates come from the host backend's `a2ui_metadata` and
`ash_a2ui` domains (pass `gettext: MyAppWeb.Gettext` to `use AshJourneys.Journeys`).
When the host's catalogs are named differently from the journey's locales (French
filed as `fr_CA` for a journey declared in `:fr`), say which Gettext locale serves
each one with `gettext_locales: [fr: "fr_CA"]`; runs, the lock and pages keep the
journey's locale.

| Task | What it does |
|---|---|
| `mix ash_journeys.gettext.extract` | Writes every msgid the journeys and manuals say to `priv/gettext/journeys.pot`. With `--check-up-to-date` it writes nothing and fails when the file differs from what extraction would write. With `--check-translated` it writes nothing and fails when a locale a journey or manual declares (other than Gettext's default locale, the one the msgids are written in) has no translation for a msgid it says. |
| `mix ash_journeys.export` | Writes `docs/journeys/<locale>/<journey>.md` for each journey in each locale it declares, with its figures as `docs/journeys/figures/<digest>.png`. `--out`, and `--figures` with `--figures-ref`, say where. |

`export` reads only `priv/journeys/`: the lock and the approved runs, never a run in
progress. It refuses the whole export, writing nothing, when a journey is
unapproved, stale, altered since approval, or drifted: a label or translation
resolves differently than the approved run recorded, or no longer resolves. A
renamed button or a changed translation therefore needs a new run, approved,
before any page says it. Pages name each figure by the digest the lock records. A capture paints
masked regions magenta (`AshJourneys.Export.capture_mask_color/0`); published
figures show them in a neutral grey, and a figure with no masked pixel is the
approved file byte for byte.

## Manuals

A manual holds proven journeys in a chosen order under one title, as a book for
one audience. It is a projection like the pages: it says only what approved runs
prove.

```elixir
defmodule MyApp.Manuals do
  use AshJourneys.Manual

  manual :administrators do
    title "Administering people and teams"
    journeys [:revoke_a_leavers_access, :create_and_rename_a_team]
    locales [:en, :fr]
    persona :admin, "Administrator"
    persona :leaver, "The person leaving"
  end
end
```

```elixir
config :ash_journeys,
  journeys: [MyApp.Journeys.Offboarding, MyApp.Journeys.Teams],
  manuals: [MyApp.Manuals]
```

A journey names a persona (`persona :leaver, :member`) but never says how a
reader calls it, so the manual labels each persona its journeys name. When the
module compiles, the verifier checks that every journey it holds is declared by a
module in `config :ash_journeys, journeys: [...]`, that each declares every
locale the manual is made in, that every persona has exactly one label and every
label names a persona, and that the journeys share one Gettext backend.

The title, the persona labels and the manual's fixed strings
(`AshJourneys.Manual.strings/0`: the step table's column headers, a word for each
kind of note, and the proof line) are msgids in the `journeys` domain;
`mix ash_journeys.gettext.extract` collects them with the journeys' own.

`AshJourneys.Manual.content(root, declared, manual, locale)` is a manual in one
locale as plain data: its title and strings, then each journey as
`AshJourneys.Index.guide/5` gives it, with each step's persona label, a proof
line, and each figure's published bytes and raster hash
(`AshJourneys.Export.published_figure/4`, the bytes the pages publish). A
journey's text is what its approved run recorded. When any journey it holds is
unapproved, unrecorded, stale, altered or drifted in that locale, or a manual
string has no translation there, it refuses the whole manual with every reason.
There is no partial manual.

A manual has its own content hash (`hash/1`) over its declaration and the fixed
strings. The journeys keep theirs: declaring a manual changes no journey's hash
and no lock entry.

### The PDF

`mix ash_journeys.manual` renders each configured manual in each of its locales
as `priv/journeys/manuals/<manual>/<locale>.pdf`, with
[ash_paper](https://github.com/lukegalea/ash_paper). ash_paper is an optional
dependency: add it beside ash_journeys, at the ref this package's `mix.exs` pins,
and name the theme the manuals render with, a call that returns an
`AshPaper.Theme`:

```elixir
{:ash_paper, github: "lukegalea/ash_paper", ref: "<the ref ash_journeys pins>"}
```

Mix holds a project to that ref even though the dependency is optional: a project
that declares ash_paper at any other ref, or without one, gets "Dependencies have
diverged" from `mix deps.get`, including a project that has ash_journeys only in
`:test`. So a bump of ash_journeys that moves its ash_paper ref moves the
project's ref with it. A project that must keep another ash_paper declares it with
`override: true` instead. The rendering modules compile only with an ash_paper
that has figures (`AshPaper.Raster`); with an older one they are skipped, the rest
of ash_journeys compiles, and the task says it needs a newer ash_paper.

```elixir
config :ash_journeys, manual_theme: {MyApp.Paper, :theme, ["plain"]}
```

The modules that render (`AshJourneys.Manual.Paper` and its `Schema` and
`Layout`) compile only when ash_paper is present; without it the core compiles
the same (CI runs `mix compile --no-optional-deps --warnings-as-errors`), and the
task says it needs ash_paper and exits non-zero.

The PDF has the manual's title, a contents list (each journey's title and page,
also as PDF bookmarks), and a section per journey: its title, its goal, a table of
its steps (number, who, what to do, with each `ui/1` label in bold and the notes
after the narration) with each step's figures in a full-width row under it, and the
line naming the run that proves it. A figure is the approved figure as the site
publishes it (`AshJourneys.Export.published_figure/4`: masked regions painted
neutral), at the text width, never re-cropped or resized, with the step's first
`say` as its alt text. Before anything is written, each PDF must pass two checks:

1. ash_paper reads it back against the payload it rendered, and every block must
   pass, never `:failed` or `:unmeasured`. The steps must print in order, each cell
   whole: a word no line can break that runs past its column or off the page fails.
   Each figure is checked by its pixels: it is printed once, exactly one image is
   printed between its marks, and its decoded pixels hash to the published
   figure's (`AshPaper.Raster.hash/1`); an image that is no figure's fails;
2. each step cell, heading and goal, as the read-back reads it, must equal what the
   declaration resolves to now (`AshJourneys.L10n.texts/3`, the persona label and
   the notes' words, translated afresh), and each step's figures, and no others,
   must follow its row in the order the step declares them, computed without the
   payload. A step printed in the wrong row, under the wrong persona or with other
   words, or a figure under the wrong step, fails, naming the manual, locale,
   journey and step.

A figure is decoded twice, at render and at read-back, and never past
`max_figure_pixels` (`AshJourneys.Manual.Paper.limits/0`): 4,000,000 pixels, about
four times the largest approved figure so far (a 1280×800 viewport, 1,024,000
pixels). A larger figure refuses the manual, naming the journey, step and figure.
ash_paper prints 8-bit RGB or RGBA PNGs that are not interlaced, which is what a
browser writes for a screenshot.

When any manual or locale fails either check, or a journey it holds is not proven,
nothing is written.

A manual is derived, never approved: the journeys' approvals are the only human
sign-off. The task writes `priv/journeys/manuals.lock.json` (`AshJourneys.Manual.Lock`),
which records, per manual and locale, the PDF's SHA-256, its document id and page
count, the manual's hash, the layout, schema and theme hashes, ash_paper's pins
(Typst, the fonts and the kernel files), and each journey's declaration hash,
approved `manifest_sha256` and the SHA-256 of each figure's published bytes.
`mix ash_journeys.manual --check` makes every manual again and fails, naming each
difference, when a PDF's bytes or any lock field is not what it makes now: after a
journey is approved again, or the manual, the theme, the layout, the schema or
ash_paper's pins change, when a figure's published bytes are not the ones the lock
records (naming the journey, step and figure), or when a PDF or the lock was
edited by hand. An approved figure file changed on disk is refused before anything
renders, as the journey being altered (`AshJourneys.Lock.verify/6`). After `mix ash_journeys.approve`, the task lists the
manuals the approval made stale; it does not render them.

The layout and schema are ash_paper's to lock as well: add them to the host's
lists, so a change to either shows as drift in `priv/paper.lock.json`:

```elixir
config :ash_paper,
  schemas: [AshJourneys.Manual.Paper.Schema],
  layouts: [AshJourneys.Manual.Paper.Layout]
```

## In-app help and agent answers

`AshJourneys.Index` answers, as plain data, what in-app help and agent tools ask:

| Function | Answers |
|---|---|
| `for_surface(declared, surface)` | The journeys that open, land on or act on a surface. |
| `references(journey)` | A journey's surfaces (opened, landed on, acted on), the tables it frames or acts in, each row action and each submitted form with the Ash resource and action it runs, from the surface's A2UI manifest, each state-machine edge (resource, action, from, to) a row action or submitted form may take, and each process task it expects, with its state and subject. |
| `status(root, lock, journey, locale)` | `{:proven, %{commit:, run_id:, browser:, locale:}}` from the approved run's manifest, or `{:not_proven, refusal, reasons}` from `AshJourneys.Lock.verify/6`. |
| `guide(root, lock, journey, locale)` | The journey in a locale as a guide shows it: its title, goal, outcome and steps (narration as the approved run recorded it, figures by digest) only when it is proven. |

The same rule holds: a journey that is not proven in a locale says nothing there,
and a proof names the commit its approved run recorded, not the current one.

`AshJourneys.Tour.for_surface(root, lock, journey, surface, locale)` is a journey's
tour of one surface, as plain data for a host to play on the page the reader has
open: the steps the main persona (the first one declared) takes on that surface, in
order, each with a title and body from the approved run's texts and the anchor of
the element it acts on, and the step where the journey continues. An anchor is the
selector the surface's A2UI manifest names for that element, with the manifest
locator's shadow flag, and, for a control on a row, the row frame to find it in (any
row the reader can see, not the world's named one). A journey that is not proven
gives no tour, with `AshJourneys.Lock.verify/6`'s refusal and reasons; so does a
surface the main persona takes no step on (`:no_steps`), and a step whose target
has no anchor refuses the whole tour (`:unanchored`), naming the step and the
surface. Nothing in it is a player's type.

`AshJourneys.A2ui.HelpArticle.node(root, lock, journey, locale, opts)` is a guide as
the admin catalog's `helpArticle` component (ash_a2ui's admin catalog, 3.21): a
plain JSON-ready map, built from `guide/5`, that compiles with ash_a2ui present and
names none of its functions. A step's paragraphs are its `say`s, with the `ui/1`
labels as `strong` runs; its notes carry the word for their kind in the reader's
language (the manual's `:info`, `:tip` and `:warning` strings); its figures are the
approved files, at the size approved, addressed by the host's `:figure_url`
function (called with the file's digest). `:tour_surface` and `:show_me` (the host's
label and action) set `showMe` only when the journey has a proven tour of that
surface; a refused tour leaves it out. A journey that is not proven gives no node,
with `guide/5`'s refusal and reasons, and so does a word the backend cannot
translate (`:untranslated`), a figure without an address (`:figure_url`) and a
paragraph that no longer reads as the approved run recorded it (`:drifted`). The
module compiles only when ash_a2ui is present; `mix compile --no-optional-deps`
skips it.

`AshJourneys.JourneyGuide` is a resource fragment over the index, for a host that
serves guides through Ash (and so through its policies and APIs):

```elixir
defmodule MyApp.Help.JourneyGuide do
  use MyApp.Resource,
    domain: MyApp.Help,
    data_layer: Ash.DataLayer.Simple,
    fragments: [AshJourneys.JourneyGuide]

  # policies and tenancy are the host's
end
```

Its read actions are `:read` (locale), `:for_surface` (surface, locale) and `:get`
(id, locale). They read the journeys `config :ash_journeys, journeys: [...]` names,
and the lock under `config :ash_journeys, root: :my_app` (the application's
directory) or a path, and apply the query's filter, sort and limit. A read proves only
the guides it returns when the filter and sort name what a journey declares (`id`,
`locale`, `kind`, `surfaces`): write a policy's filter on those, because proving a guide
reads and checks all its figures.

## Cucumber Messages

`mix ash_journeys.export.messages tmp/journeys/runs/<run-id>` writes one run as a
[Cucumber Messages](https://github.com/cucumber/messages) NDJSON stream (to standard
output, or to `--out FILE`), so report tooling that reads that protocol can read it.
Figures are attachments by sha256 and media type, referenced by their `file:` URL
unless `--embed` carries the bytes. It is a projection of the run's manifests,
checked against the configured journeys:

- a step is `PASSED` only when the run passed with no retry and the step is a
  measured first-attempt pass of its declaration (the persona, cursor window, expected
  trace and declared figures that approval checks); a retried, errored or unmeasured
  step is `UNKNOWN`, and says why;
- a run that needed a retry passes no step, and its test case's `attempt` is the
  run's retries;
- a declared step the run did not record is `UNDEFINED`;
- a run of another declaration, or of a journey no configured module declares,
  passes no step, since nothing can check it;
- `testRunFinished.success` is true only when every manifest passed with no retry, in
  a declared locale, and every step is `PASSED`;
- each test case ends with an evidence check, an `AFTER_TEST_CASE` hook step that
  passes only when the case counts towards `testRunFinished.success` and otherwise
  fails with the reasons. Report tooling judges a case by its most severe step and
  ranks `UNKNOWN` below `PASSED`, so without it a case of passed steps and one
  unmeasured step would read as a pass;
- a manifest records no clock, so timestamps are the epoch and durations zero;
- a missing, malformed or misfiled manifest exports nothing and fails the task.

Each journey and locale has a `source` and its `gherkinDocument`, and its pickle names
the scenario and steps it comes from, so tooling that resolves a pickle through its
document can read the stream. The source uses Gherkin's English keywords and `*`
steps with no `# language:` header, whatever the run's locale; the locale is the
pickle's `language`.

Every message is validated in tests against the published JSON schema, vendored at
`test/fixtures/cucumber_messages/` with its version and licence (MIT). Tests tagged
`:cucumber_js` also read exported streams with `@cucumber/gherkin`, `@cucumber/query`
and `@cucumber/junit-xml-formatter` (pinned in `test/cucumber_js/`); they need node and
`npm ci --prefix test/cucumber_js`, and CI always runs them.

## Prior art

The ideas come from Specification by Example and Living Documentation (Adzic,
Martraire), the Screenplay pattern (Serenity BDD), Concordion and Doc Detective.
This package applies them to an Ash application's own metadata.

## Install

The package is pinned by GitHub ref and is not on Hex:

```elixir
{:ash_journeys, github: "lukegalea/ash_journeys", ref: "<commit sha>"}
```

ash_a2ui, ash_bpmn and ash_state_machine are optional dependencies: add the ones
your journeys name surfaces' tables and forms, process tasks or transitions through.
ash_paper is optional too: add it to render manuals (see [The PDF](#the-pdf)).

Add `:ash_journeys` to `import_deps` in your `.formatter.exs`, so `mix format`
writes journeys and manuals without parentheses (`journeys [:a, :b]`, not
`journeys([:a, :b])`). The package exports the rule for both DSLs.

MIT licensed.

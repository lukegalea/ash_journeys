# Declaring journeys

[Back to the README](../../README.md)

## Steps and what is checked

The [README](../../README.md#the-idea-in-thirty-seconds) has a first journey.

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

A page can pin acts: buttons that stay in view and run an Ash action on the record
the page is about (`pinned_acts` of an `AshA2ui` surface). `press` presses one, by
the name the manifest lists, and the `expect` after it says what it caused: the page
it lands on, the record it changed, the trace of its action, or that it was turned
down:

```elixir
step :approve, as: :reviewer do
  open :review
  press :approve, on: :proposal
  say "Choose %{act}.", act: ui({:press, :approve})
  expect record: {:proposal, state: :approved}
end

step :decide, as: :reviewer do
  press :decide, on: :proposal, confirm: true, values: [verdict: "yes"]
  figure :prompt, frame: :dialog
  say "Choose %{act}, give a verdict and confirm.", act: ui({:press, :decide})
  expect lands_on: :queue
end

step :own_proposal, as: :proposer do
  open :review
  press :approve, on: :proposal
  say "Choose %{act}.", act: ui({:press, :approve})
  expect refused: true
end
```

`on:` is the world binding whose record the act runs on, when it is not the record
the page is about; leave it out for the page's own. `confirm: true` declares that
the act asks for confirmation (an act with `prompt_fields`, or one that previews its
effects) and the journey gives it, and only then may a `figure` frame `:dialog`;
`values:` fills the prompt, by field name. The verifiers check, when the module
compiles, that the page pins the act, that `confirm` is what the act asks for, that
each value names a prompt field and casts, and that each required prompt field has
one. The start-of-run check confirms the catalog the run renders draws the act (the
basic catalog pins none). A runner records each press as an interaction naming the
act (`"act"`).

`expect refused: true` says the step was turned down, whatever the reason: a `press`
whose action refuses the actor or the record, or an `open` the persona may not make.
The page shows the refusal and nothing was written, so it cannot also expect a
`trace`, `record`, `lands_on` or `task`; give those to an `expect` of their own. It
does not say which rule refused: a journey that must show why says it in a `say`, and
the rule itself is proved by the resource's tests.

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
| `:acceptance` | Its runs are evidence that the application meets its acceptance criteria. [`ash_acceptance`](https://github.com/lukegalea/ash_acceptance) reads the purpose from the IR. |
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

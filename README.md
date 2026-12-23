# AshJourneys

<!-- package-card:overview:start -->

Declare a user journey once, checked against your Ash application when it compiles. Approved browser runs of it become how-to pages, in-app help and PDF manuals.

- **Status:** early. 0.x and git only. The API will change.
- **On the [spectrum](https://github.com/lukegalea/ash_enterprise/blob/main/docs/manifesto/08-models-observe-declarations-decide.md#the-spectrum):** a rule, a decision table or a constraint. A journey is checked at compile time, and only a recorded run proves it.
- **Where it fits:** [the domain map](https://github.com/lukegalea/ash_enterprise/blob/main/docs/DOMAIN-MAP.md).

<!-- package-card:overview:end -->

## The idea in thirty seconds

A journey says how one persona reaches one goal. Its steps name things your application already declares, such as
surface ids, Ash actions and A2UI table and row-action ids, never CSS selectors or prose to be matched:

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

The compiler checks those names when the module compiles, so a rename fails the build instead of leaving a page
out of date. [Declaring journeys](documentation/topics/declaring-journeys.md) lists every check.

## Why a journey and not a written guide

**A projection may show only what a passing run of the same journey version recorded.** A runner walks the
journey in a browser. `mix ash_journeys.approve` commits the run's figures and their hashes to a lock file, and
`mix ash_journeys.lock --check` fails when a journey is newer than its approved run: its declaration, the browser
build the lock pins, or the text and labels it resolves to. The pages, the in-app help and the manuals are all
made from approved runs.

## Installation

Not on Hex. As a git dependency:

```elixir
{:ash_journeys, github: "lukegalea/ash_journeys"}
```

- Elixir `~> 1.18`; CI runs 1.20.4 with OTP 27.3.4. A project that adds `ash_a2ui` needs the Elixir that
  `ash_a2ui` asks for. No database is needed by this package.
- It brings [`scoped_env`](https://github.com/lukegalea/scoped_env), a git dependency pinned to tag `v0.2.0`.
- Add `:ash_journeys` to `import_deps` in `.formatter.exs`, so journeys and manuals are written without parentheses.
- `ash_a2ui`, `ash_bpmn` and `ash_state_machine` are optional: add the ones your journeys name tables and forms,
  process tasks or transitions through.
- `ash_paper`, for PDF manuals, is optional and pinned to a commit. Mix holds your project to that commit; see
  [Pages and manuals](documentation/topics/pages-and-manuals.md#the-pdf).
- A resource with policies needs a SAT solver, which your project supplies.

## Works with

<!-- package-card:works-with:start -->

| With | You get | How it arrives | Where they join |
|---|---|---|---|
| `ash_a2ui` | Tables, forms and row actions a journey names are checked against the surface's manifest, and a guide renders as a help article. | optional dependency | [code](lib/ash_journeys/surface_lookup.ex) |
| `ash_bpmn` | A step can expect a process instance to be waiting at, or past, a user task. | optional dependency | [code](lib/ash_journeys/process_lookup.ex) |
| `ash_state_machine` | A run fails before its first step when a record cannot take a transition the journey needs. | optional dependency | [code](lib/ash_journeys/transitions.ex) |
| `ash_paper` | Proven journeys become a PDF manual that is read back and checked before it is written. | optional dependency | [code](lib/ash_journeys/manual/paper.ex) |
| `ash_browser_tests` | A browser walks each journey and writes the run that approval reads. | joined by the host, or by the other package | [code](lib/ash_journeys/tour.ex) |
| `ash_acceptance` | Runs of journeys marked for acceptance count as evidence for acceptance criteria. | joined by the host, or by the other package | [code](lib/ash_journeys/purpose.ex) |

<!-- package-card:works-with:end -->

## What it adds

<!-- package-card:surfaces:start -->

| Surface | Kind |
|---|---|
| [`use AshJourneys.Journeys`](lib/ash_journeys/journeys.ex) | DSL: journeys and their steps |
| [`use AshJourneys.Manual`](lib/ash_journeys/manual.ex) | DSL: journeys as a book |
| [`mix ash_journeys.approve`, `.lock`, `.impact`, `.drift`](lib/mix/tasks/ash_journeys.approve.ex) | tasks: approve runs and keep them honest |
| [`mix ash_journeys.export`, `.manual`](lib/mix/tasks/ash_journeys.export.ex) | tasks: pages and PDFs |
| [`AshJourneys.Index`, `Tour`, `JourneyGuide`](lib/ash_journeys/index.ex) | in-app help and agent answers |
| [`AshJourneys.Coverage.report/3`](lib/ash_journeys/coverage.ex) | function: surfaces no journey names |
| [`SurfaceRegistry`, `Persona`, `World`](lib/ash_journeys/world.ex) | behaviours your application implements |

<!-- package-card:surfaces:end -->

## See it working

<!-- package-card:journeys:start -->

A worked example that CI runs: [`test/ash_journeys/lock_test.exs`](test/ash_journeys/lock_test.exs).

<!-- package-card:journeys:end -->

## What it does not do

<!-- package-card:limits:start -->

- It has no browser. Walking a journey is `ash_browser_tests`' job.
- You supply the surface registry, the personas and the seeded world.
- A run is approved only from a GitHub Actions job, looked up with the `gh` command.
- A pending journey is compiled but never run, approved or published.
- An A2UI surface manifest must be version 3.

<!-- package-card:limits:end -->

## Guides

- [Declaring journeys](documentation/topics/declaring-journeys.md): steps, verification, preflight, purposes,
  pending journeys and journeys across two apps.
- [Runs, approval and the lock](documentation/topics/runs-and-approval.md): manifests, the tasks, evidence and
  operated runs.
- [Pages and manuals](documentation/topics/pages-and-manuals.md): translation, Markdown export and PDF manuals.
- [Help, coverage and exports](documentation/topics/help-and-exports.md): the coverage report, in-app help, tours,
  the guide resource and Cucumber Messages.
- [Usage rules](usage-rules.md): short rules for people and coding agents.
- [Changelog](CHANGELOG.md).

## Development

```sh
mix deps.get
mix test
```

CI also checks formatting, the Spark formatter, warnings as errors and a compile without the optional
dependencies; see [the workflow](.github/workflows/ci.yml). Tests tagged `:cucumber_js` need Node and
`npm ci --prefix test/cucumber_js`.

## Licence

MIT. See [LICENSE](LICENSE).

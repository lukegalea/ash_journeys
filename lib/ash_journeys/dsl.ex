defmodule AshJourneys.Dsl do
  @moduledoc """
  The journey DSL. A module uses it through `AshJourneys.Journeys`.

  A journey's steps reference what the application already declares, and the
  verifiers check every reference when the module compiles:

    * anchors (`primary_action`, `reveal`, `select_card`, `tab`, `sort`, `page`,
      and `back to: …, anchor: …`) against the `anchors` of the `AshA2ui.Manifest`
      of the surface the step acts on: the anchor exists, and is of the kind the
      step needs (`anchored_kinds/0`);

    * surface ids (`open`, `lands_on`, `ui/1`) against the host's
      `AshJourneys.SurfaceRegistry`;
    * pinned-act names (`press`) against the manifest's `pinned_acts`;
    * row-action and table ids (`row_action`, `frame: {:table, id}`,
      `ui({:row_action, id})`) against the `AshA2ui.Manifest` of the surface the
      step's persona is on;
    * form, field, wizard step, table, section and primary action ids (`fill`,
      `submit`, `next_step`, `back`, `open_row`, `search`, `expect shows:`,
      `frame: {:form | :section, id}` and their `ui/1` labels) against that
      manifest, and every `fill` value cast against the form action's input;
    * Ash actions (`expect trace: [{:ash_action, name}]`) against the resource the
      row action runs on;
    * process tasks (`expect task:`) against the BPMN the host's
      `AshJourneys.ProcessRegistry` gives, compiled by ash_bpmn: the process
      exists and the task is one of its user tasks.

  Those checks are the A2UI provider's (`AshJourneys.Anchors.A2ui`). A module that
  walks more than one app (`use AshJourneys.Journeys, apps: …`) checks each step
  on its app (`in:`) with that app's provider: `AshJourneys.Anchors.Dom` checks the
  anchors `click`, `fill … with:`, `select`, `expect text:` and `expect row:` name
  against the app's DOM manifest, and a step kind an app does not support is an
  error.

  They also check the journey on its own terms: personas, bound records, narration,
  placeholders and masks, `await` and `expect request:`
  (`AshJourneys.Verifiers.VerifyJourney`).

  Verification errors carry the location of the declaration they are about. Like
  every Spark verifier, they are reported when the module is verified and fail
  `mix compile --warnings-as-errors`.
  """

  alias AshJourneys.Dsl

  @trace_kinds [
    :browser_event,
    :browser_connect,
    :live_mount,
    :handle_event,
    :ash_action,
    :query,
    :job_producer,
    :job_consumer
  ]

  @offset_units [:second, :minute, :hour, :day]

  @http_methods [:get, :post, :put, :patch, :delete, :head, :options]

  # Each step kind that acts through an `AshA2ui.Manifest` anchor, and the anchor
  # kind it names. `back` names one only when it goes back in the browser.
  @anchored %{
    primary_action: :primary_action,
    reveal: :reveal,
    select_card: :card,
    tab: :tab,
    sort: :sort,
    page: :page,
    back: :history
  }

  @doc """
  The step kinds that act through an `AshA2ui.Manifest` anchor, each with the
  anchor kind it names (`AshA2ui.Manifest.anchor_kinds/0`). A `back` names one only
  when it goes back in the browser (`back to: …, anchor: …`).
  """
  @spec anchored_kinds() :: %{atom() => atom()}
  def anchored_kinds, do: @anchored

  @doc "The HTTP methods `expect request: {:http, method, route}` may name."
  @spec http_methods() :: [atom()]
  def http_methods, do: @http_methods

  @doc "The span kinds a trace chain may name, as `AshBrowserTests.Trace` matches them."
  @spec trace_kinds() :: [atom()]
  def trace_kinds, do: @trace_kinds

  @open %Spark.Dsl.Entity{
    name: :open,
    describe: """
    Opens a surface by its id in the app's surface registry. Bindings name the
    bound records the surface's address takes, for a runner that builds its URL
    from them.
    """,
    examples: ["open :users", "open :item, item: :item"],
    target: Dsl.Open,
    args: [:surface, {:optional, :bindings, []}],
    schema: [
      surface: [type: :atom, required: true, doc: "The surface id."],
      bindings: [
        type: :keyword_list,
        default: [],
        doc: "Address parameter to the binding whose record fills it."
      ]
    ]
  }

  @row_action %Spark.Dsl.Entity{
    name: :row_action,
    describe: """
    Performs a row action on the row of a bound world record. The id is the
    action's `AshA2ui.Manifest` id (`"<table>.<action>"`) on the surface the
    persona is on.
    """,
    examples: [~S|row_action "people.deactivate", on: :leaver, confirm: true|],
    target: Dsl.RowAction,
    args: [:id],
    schema: [
      id: [type: :string, required: true, doc: "The row action's manifest id."],
      on: [type: :atom, required: true, doc: "The world binding whose row it acts on."],
      confirm: [
        type: :boolean,
        default: false,
        doc: "The action asks for confirmation and the journey confirms it."
      ]
    ]
  }

  @press %Spark.Dsl.Entity{
    name: :press,
    describe: """
    Presses an act the page pins: an `act` of the surface's `pinned_acts`, named as
    the `AshA2ui.Manifest` of the surface the persona is on names it. `on` is the
    world binding whose record the act runs on, when that is not the record the page
    is about. `confirm: true` says the act asks for confirmation, which the journey
    gives, and `values` gives the prompt an act opens, by field name.

    What the press causes is asserted by the `expect` that follows it: `lands_on`,
    `record` and `trace` as for any step, or `refused: true` when the act is turned
    down and nothing is written.
    """,
    examples: [
      "press :approve",
      "press :decide, on: :proposal, confirm: true, values: [verdict: \"yes\"]"
    ],
    target: Dsl.Press,
    args: [:act],
    schema: [
      act: [type: :atom, required: true, doc: "The act's name in the manifest's `pinned_acts`."],
      on: [
        type: :atom,
        doc: "The world binding whose record the act runs on, when not the page's own."
      ],
      confirm: [
        type: :boolean,
        default: false,
        doc: "The act asks for confirmation and the journey confirms it."
      ],
      values: [
        type: :keyword_list,
        default: [],
        doc: "The prompt's field values, by field name."
      ]
    ]
  }

  @fill %Spark.Dsl.Entity{
    name: :fill,
    describe: """
    Fills fields of a form on the surface the persona is on. The id is the form's
    `AshA2ui.Manifest` id (`"form.create"` or `"form.update"`), and each value is
    cast against the input of the form's Ash action it fills. An edit form edits
    the record the persona last opened with `open_row` on the form's table.

    On an app addressed by a DOM manifest (`AshJourneys.Anchors.Dom`),
    `fill anchor, with: value` types the value into the input the anchor names.
    """,
    examples: [
      ~S|fill "form.create", name: "Platform", code: "PLT"|,
      ~S|fill "item.title", with: "Renewed"|
    ],
    target: Dsl.Fill,
    args: [:form, {:optional, :values, []}],
    transform: {Dsl.Fill, :transform, []},
    schema: [
      form: [
        type: :string,
        required: true,
        doc: "The form's manifest id, or the DOM anchor of the input."
      ],
      values: [
        type: :keyword_list,
        default: [],
        doc: "Field name to value, each JSON data (a string, number, boolean or atom)."
      ]
    ]
  }

  @submit %Spark.Dsl.Entity{
    name: :submit,
    describe: """
    Submits a form, by its manifest id. `as` binds the record it created or updated,
    so later steps can name it like a world binding (`open_row … on: :team`).
    """,
    examples: [~S|submit "form.create", as: :team|],
    target: Dsl.Submit,
    args: [:form],
    schema: [
      form: [type: :string, required: true, doc: "The form's manifest id."],
      as: [type: :atom, doc: "A binding for the record the form created or updated."]
    ]
  }

  @next_step %Spark.Dsl.Entity{
    name: :next_step,
    describe: "Moves a stepped form, by its manifest id, on to its next step.",
    examples: [~S|next_step "form.create"|],
    target: Dsl.NextStep,
    args: [:form],
    schema: [form: [type: :string, required: true, doc: "The form's manifest id."]]
  }

  @back %Spark.Dsl.Entity{
    name: :back,
    describe: """
    Goes back. `back "form.create"` moves a stepped form, by its manifest id, back
    to its previous step. `back to: surface, anchor: id` goes back in the browser's
    history to `surface`, whose table the `:history` anchor `id` of its
    `AshA2ui.Manifest` names (`"<table>.history"`), and the run proves the page,
    filters and sort that table had when the persona left it came back with it.
    """,
    examples: [~S|back "form.create"|, ~S|back to: :contracts, anchor: "contracts.history"|],
    target: Dsl.Back,
    args: [{:optional, :form}],
    schema: [
      form: [type: :string, doc: "The stepped form's manifest id."],
      to: [type: :atom, doc: "The surface the browser goes back to."],
      anchor: [type: :string, doc: "The `:history` anchor on `to`."]
    ]
  }

  @open_row %Spark.Dsl.Entity{
    name: :open_row,
    describe: """
    Opens the row of a bound record in a table, by the table's manifest id: the
    table's primary action where the catalog draws one, else the row's select.
    """,
    examples: [~S|open_row "teams", on: :team|],
    target: Dsl.OpenRow,
    args: [:table],
    schema: [
      table: [type: :string, required: true, doc: "The table's manifest id."],
      on: [type: :atom, required: true, doc: "The binding whose row it opens."]
    ]
  }

  @search %Spark.Dsl.Entity{
    name: :search,
    describe: "Types text into a table's search box, by the table's manifest id.",
    examples: [~S|search "teams", "Platform"|],
    target: Dsl.Search,
    args: [:table, :text],
    schema: [
      table: [type: :string, required: true, doc: "The table's manifest id."],
      text: [type: :string, required: true, doc: "The text typed."]
    ]
  }

  @primary_action %Spark.Dsl.Entity{
    name: :primary_action,
    describe: """
    Clicks the primary action on the row of a bound record. The anchor is a
    `:primary_action` anchor of the `AshA2ui.Manifest` of the surface the persona
    is on (`"<table>.primary_action"`); the run proves the click landed on the
    record.
    """,
    examples: [~S|primary_action "contracts.primary_action", on: :lease|],
    target: Dsl.PrimaryAction,
    args: [:anchor],
    schema: [
      anchor: [type: :string, required: true, doc: "The `:primary_action` anchor's id."],
      on: [type: :atom, required: true, doc: "The binding whose row it opens."]
    ]
  }

  @reveal %Spark.Dsl.Entity{
    name: :reveal,
    describe: """
    Reveals the values behind a "+N more" tag on the row of a bound record. The
    anchor is a `:reveal` anchor of the surface's manifest
    (`"<table>.reveal.<column>"`); the run proves the revealed list is the row's.
    """,
    examples: [~S|reveal "contracts.reveal.property_name", on: :lease|],
    target: Dsl.Reveal,
    args: [:anchor],
    schema: [
      anchor: [type: :string, required: true, doc: "The `:reveal` anchor's id."],
      on: [type: :atom, required: true, doc: "The binding whose row it reveals."]
    ]
  }

  @select_card %Spark.Dsl.Entity{
    name: :select_card,
    describe: """
    Selects a summary card the page draws over a table. The anchor is a `:card`
    anchor of the surface's manifest (`"<table>.card.<card>"`); the run proves the
    table's filters became the card's.
    """,
    examples: [~S|select_card "contracts.card.expiring_soon"|],
    target: Dsl.SelectCard,
    args: [:anchor],
    schema: [anchor: [type: :string, required: true, doc: "The `:card` anchor's id."]]
  }

  @tab %Spark.Dsl.Entity{
    name: :tab,
    describe: """
    Selects a tab the page draws for one of a table's presets. The anchor is a
    `:tab` anchor of the surface's manifest (`"<table>.tab.<preset>"`); the run
    proves the table's preset became the tab's.
    """,
    examples: [~S|tab "contracts.tab.archived"|],
    target: Dsl.Tab,
    args: [:anchor],
    schema: [anchor: [type: :string, required: true, doc: "The `:tab` anchor's id."]]
  }

  @sort %Spark.Dsl.Entity{
    name: :sort,
    describe: """
    Sorts a table by a header, clicking it until the table sorts by the header's
    field in `direction`. The anchor is a `:sort` anchor of the surface's manifest
    (`"<table>.sort.<column>"`).
    """,
    examples: [~S|sort "contracts.sort.name", :desc|],
    target: Dsl.Sort,
    args: [:anchor, :direction],
    schema: [
      anchor: [type: :string, required: true, doc: "The `:sort` anchor's id."],
      direction: [type: {:in, [:asc, :desc]}, required: true, doc: "`:asc` or `:desc`."]
    ]
  }

  @page %Spark.Dsl.Entity{
    name: :page,
    describe: """
    Turns a table's page to the `:next` or the `:previous` one. The anchor is a
    `:page` anchor of the surface's manifest (`"<table>.page"`); the run proves the
    page number moved by one. A turn past the last page, or before the first,
    fails.
    """,
    examples: [~S|page "contracts.page", :next|],
    target: Dsl.Page,
    args: [:anchor, :to],
    schema: [
      anchor: [type: :string, required: true, doc: "The `:page` anchor's id."],
      to: [type: {:in, [:next, :previous]}, required: true, doc: "`:next` or `:previous`."]
    ]
  }

  @click %Spark.Dsl.Entity{
    name: :click,
    describe: """
    Clicks an anchor of the app's DOM manifest (`AshJourneys.Anchors.Dom`), by its
    id. An anchor is a test id, or a role and a translation key; never a CSS
    selector.
    """,
    examples: [~S|click "items.save"|],
    target: Dsl.Click,
    args: [:anchor],
    schema: [
      anchor: [
        type: :string,
        required: true,
        doc: "The DOM anchor's id, or its scoped name (`scope/id`)."
      ]
    ]
  }

  @select %Spark.Dsl.Entity{
    name: :select,
    describe: """
    Chooses an option, by its value or label, of the select a DOM anchor names
    (`AshJourneys.Anchors.Dom`).
    """,
    examples: [~S|select "item.status", option: "done"|],
    target: Dsl.Select,
    args: [:anchor],
    schema: [
      anchor: [
        type: :string,
        required: true,
        doc: "The DOM anchor's id, or its scoped name (`scope/id`)."
      ],
      option: [type: :string, required: true, doc: "The option's value or label."]
    ]
  }

  @await %Spark.Dsl.Entity{
    name: :await,
    describe: """
    Waits until the host's `AshJourneys.Probe` says the record bound to `binding`
    is visible as `kind` to the app the step walks, for at most `within`
    milliseconds. The wait is measured. Running out of time errors the step,
    saying where the record stalled; it never passes.
    """,
    examples: ["await visible: {:item, :item}, within: 5_000"],
    target: Dsl.Await,
    schema: [
      visible: [
        type: {:tuple, [:atom, :atom]},
        required: true,
        doc: "`{kind, binding}`: what the probe checks, and the bound record."
      ],
      within: [
        type: :pos_integer,
        required: true,
        doc: "The most milliseconds the step waits."
      ]
    ]
  }

  @figure %Spark.Dsl.Entity{
    name: :figure,
    describe: """
    A figure captured at this point of the step. `frame` is what it shows: the
    page, the confirmation dialog, a table, or the row of a bound record.
    A form or a section frames that part of the surface, by its manifest id.
    `highlight` outlines a bound record's row. Every `mask` entry names a region
    the host knows (a request-time label, say) and gives it a fixed width, so
    the masked text cannot move the layout around it.
    """,
    examples: [
      ~S|figure :people, frame: {:table, "people"}, highlight: {:row, :leaver}, mask: [{:as_of, width: "6rem"}]|,
      "figure :confirm, frame: :dialog"
    ],
    target: Dsl.Figure,
    args: [:name],
    schema: [
      name: [type: :atom, required: true, doc: "The figure's name, unique in the step."],
      frame: [
        type:
          {:or,
           [
             {:in, [:page, :dialog]},
             {:tuple, [{:in, [:table, :form, :section]}, :string]},
             {:tuple, [{:in, [:row]}, :atom]}
           ]},
        default: :page,
        doc:
          "`:page`, `:dialog`, `{:table, table_id}`, `{:row, binding}`, `{:form, form_id}` or `{:section, section_id}`."
      ],
      highlight: [
        type: {:tuple, [{:in, [:row]}, :atom]},
        doc: "`{:row, binding}`: the bound record's row is outlined."
      ],
      mask: [
        type: {:list, {:or, [:atom, {:tuple, [:atom, :keyword_list]}]}},
        default: [],
        doc: ~s(Regions to mask, each `{region, width: "6rem"}`.)
      ]
    ]
  }

  @expect %Spark.Dsl.Entity{
    name: :expect,
    describe: """
    What the step must have caused. `trace` is a chain of span kinds the step's
    own spans must contain, in order; `one_correlation` requires them under one
    correlation id, and `audit` requires the audit rows that correlation id wrote.
    `record` checks a bound record's attributes; `lands_on` the surface the
    persona ends up on; `shows` what the page shows: sections by their anchor, and
    fields of a form or a section. `refused: true` says the step was turned down (an `open` the persona may not
    make, a `press` the act's action refuses): the page shows the refusal, and
    nothing was written. `task` names a BPMN user task by its process key
    and task id, and whether the instance whose subject is the record bound to
    `subject` is waiting at it or has completed it.

    `request` names requests the step must have made: a GraphQL operation by name
    and type, or an HTTP method and route (ids written as `:id`). On an app
    addressed by a DOM manifest, `text` names anchors and the text each shows, and
    `row` an anchor naming rows, the bound record whose row is shown (`on:`) and
    the texts that row shows (`text:`).
    """,
    examples: [
      "expect trace: [:handle_event, {:ash_action, :deactivate}], one_correlation: true, audit: true",
      "expect record: {:leaver, lifecycle_status: :inactive}",
      "expect lands_on: :sign_in",
      "expect refused: true",
      ~S|expect shows: [{:section, "all"}, {:field, "form.update", :name}]|,
      ~S|expect task: {"accounts.offboard", "Review", :waiting}, subject: :leaver|,
      ~S|expect request: {:graphql, "UpdateItem", :mutation}|,
      ~S|expect request: {:http, :patch, "/api/items/:id"}|,
      ~S|expect text: {"item.title", "Renewed"}|,
      ~S|expect row: {"items.row", on: :item, text: ["Renewed"]}|
    ],
    target: Dsl.Expect,
    schema: [
      trace: [
        type: {:list, {:or, [{:in, @trace_kinds}, {:tuple, [{:in, [:ash_action]}, :atom]}]}},
        default: [],
        doc: "Span kinds, in order. `{:ash_action, name}` names the action."
      ],
      one_correlation: [
        type: :boolean,
        default: false,
        doc: "The traced spans share one correlation id."
      ],
      audit: [
        type: :boolean,
        default: false,
        doc: "The traced correlation id wrote audit rows."
      ],
      record: [
        type: {:tuple, [:atom, :keyword_list]},
        doc: "`{binding, attribute: value}`."
      ],
      lands_on: [type: :atom, doc: "The surface the persona lands on."],
      shows: [
        type:
          {:list,
           {:or,
            [
              {:tuple, [{:in, [:section]}, :string]},
              {:tuple, [{:in, [:field]}, :string, :atom]}
            ]}},
        default: [],
        doc: "`{:section, id}` and `{:field, form_or_section, name}` the page shows."
      ],
      task: [
        type: {:tuple, [:string, :string, {:in, [:waiting, :completed]}]},
        doc:
          "`{process_key, task_id, :waiting | :completed}`: a user task of a process in the host's `AshJourneys.ProcessRegistry`."
      ],
      subject: [
        type: :atom,
        doc: "The binding whose record is the subject of the process instance `task` names."
      ],
      request: [
        type:
          {:wrap_list,
           {:or,
            [
              {:tuple, [{:in, [:graphql]}, :string, {:in, [:query, :mutation, :subscription]}]},
              {:tuple, [{:in, [:http]}, {:in, @http_methods}, :string]}
            ]}},
        default: [],
        doc:
          "`{:graphql, operation_name, :query | :mutation | :subscription}` or `{:http, method, route}`."
      ],
      text: [
        type: {:wrap_list, {:tuple, [:string, :string]}},
        default: [],
        doc: "`{anchor, text}`: the DOM anchor shows the text."
      ],
      row: [
        type: {:tuple, [:string, :keyword_list]},
        doc: "`{anchor, on: binding, text: [text]}`: the bound record's row, and what it shows."
      ],
      refused: [
        type: :boolean,
        default: false,
        doc:
          "The step was turned down: the page shows a refusal and the action wrote nothing. " <>
            "Put it after the `open` or `press` that was turned down."
      ]
    ]
  }

  @say %Spark.Dsl.Entity{
    name: :say,
    describe: """
    Narration, as a gettext msgid. Each `%{name}` placeholder is bound to a
    `ui/1` reference, resolved per locale when the page is rendered.
    """,
    examples: [~S|say "Open %{surface} and find the person.", surface: ui(:users)|],
    target: Dsl.Say,
    args: [:text, {:optional, :bindings, []}],
    imports: [AshJourneys.Ui],
    schema: [
      text: [type: :string, required: true, doc: "The msgid."],
      bindings: [
        type: :keyword_list,
        default: [],
        doc: "Placeholder name to `ui/1` reference."
      ]
    ]
  }

  @note %Spark.Dsl.Entity{
    name: :note,
    describe: "An aside in the narration.",
    examples: [~S|note :warning, "The next thing they do sends them to sign in."|],
    target: Dsl.Note,
    args: [:kind, :text],
    schema: [
      kind: [type: {:in, [:info, :tip, :warning]}, required: true, doc: "The kind of aside."],
      text: [type: :string, required: true, doc: "The msgid."]
    ]
  }

  @step %Spark.Dsl.Entity{
    name: :step,
    describe: "One step, taken by one persona.",
    examples: [
      """
      step :find_the_person, as: :admin do
        open :users
        say "Open %{surface} and find the person who is leaving.", surface: ui(:users)
        figure :people, frame: {:table, "people"}, highlight: {:row, :leaver}
      end
      """
    ],
    target: Dsl.Step,
    # `as` is an optional argument so that `step :name, as: :persona do … end`, whose
    # `do` block Elixir passes apart from its keywords, reaches the entity at all.
    args: [:name, {:optional, :as}],
    transform: {Dsl.Step, :transform, []},
    entities: [
      body: [
        @open,
        @row_action,
        @press,
        @fill,
        @next_step,
        @back,
        @submit,
        @open_row,
        @search,
        @primary_action,
        @reveal,
        @select_card,
        @tab,
        @sort,
        @page,
        @click,
        @select,
        @await,
        @figure,
        @expect
      ],
      narration: [@say, @note]
    ],
    schema: [
      name: [type: :atom, required: true, doc: "The step's name, unique in the journey."],
      as: [
        type: {:or, [:atom, :keyword_list]},
        required: true,
        doc: "The persona taking the step."
      ],
      in: [
        type: :atom,
        doc:
          "The app the step walks (`use AshJourneys.Journeys, apps: …`); the default app when omitted."
      ]
    ]
  }

  @persona %Spark.Dsl.Entity{
    name: :persona,
    describe: "A persona: the name steps use with `as:`, and the host role it signs in as.",
    examples: ["persona :admin, :tenant_admin"],
    target: Dsl.Persona,
    args: [:name, :role],
    schema: [
      name: [type: :atom, required: true, doc: "The persona's name in this journey."],
      role: [type: :atom, required: true, doc: "The host role (see `AshJourneys.Persona`)."]
    ]
  }

  @world %Spark.Dsl.Entity{
    name: :world,
    describe: """
    The world the journey runs in. `packs` are the host's seed packs; `bind`
    names the records the steps refer to; `clock` is the instant displayed seed
    timestamps are pinned to, and `timestamps` gives each bound record's pinned
    attributes as offsets from it.
    """,
    examples: [
      """
      world packs: [:offboarding],
            bind: [admin: {:user, :admin}, leaver: {:user, :leaver}],
            clock: ~U[2026-03-02 09:00:00Z],
            timestamps: [leaver: [created_on: {30, :minute}]]
      """
    ],
    target: Dsl.World,
    schema: [
      packs: [type: {:list, :atom}, default: [], doc: "Seed packs."],
      bind: [
        type: {:list, {:tuple, [:atom, {:tuple, [:atom, {:or, [:atom, :string]}]}]}},
        default: [],
        doc: "Binding name to a host record reference, `{kind, key}`."
      ],
      clock: [type: {:struct, DateTime}, doc: "The instant displayed timestamps are pinned to."],
      timestamps: [
        type:
          {:list,
           {:tuple,
            [
              :atom,
              {:list, {:tuple, [:atom, {:tuple, [:integer, {:in, @offset_units}]}]}}
            ]}},
        default: [],
        doc: "Binding name to `[attribute: {amount, unit}]` offsets from `clock`."
      ]
    ]
  }

  @journey %Spark.Dsl.Entity{
    name: :journey,
    describe: "A typed, versioned claim about how one persona reaches one goal.",
    target: Dsl.Journey,
    args: [:name],
    singleton_entity_keys: [:world],
    entities: [
      personas: [@persona],
      world: [@world],
      steps: [@step]
    ],
    schema: [
      name: [type: :atom, required: true, doc: "The journey's id."],
      version: [type: :pos_integer, required: true, doc: "Bumped when the claim changes."],
      purpose: [
        type: {:wrap_list, :atom},
        default: [:docs],
        doc: """
        What the journey is for: `:docs`, `:acceptance` and/or `:regression`
        (`AshJourneys.Purpose`). Only a journey whose purposes include `:docs` needs a
        `kind` and narration, and is approved and published.
        """
      ],
      kind: [
        type: {:in, [:tutorial, :how_to]},
        doc: """
        The Diátaxis kind of page it becomes. Required when its purposes include
        `:docs`.
        """
      ],
      title: [type: :string, required: true, doc: "The msgid of its title."],
      goal: [type: :string, required: true, doc: "The msgid of what the persona achieves."],
      outcome: [type: :string, required: true, doc: "The msgid of how it ends."],
      locales: [
        type: {:list, :atom},
        required: true,
        doc: "The locales its documentation is published in."
      ],
      metadata: [
        type: :keyword_list,
        default: [],
        doc: "Opaque, JSON-shaped data for the host. This package never reads it."
      ],
      pending: [
        type: :string,
        doc: """
        Why the journey cannot run yet (`pending "needs archived records in the
        world"`): a non-blank reason. A pending journey is compiled and verified, but
        each reference the host does not declare yet is collected as one of its
        blockers (`AshJourneys.Info.blockers/2`) instead of failing; once none is
        left, verification fails until `pending` is removed. It is never run,
        approved or published (`AshJourneys.Pending`).
        """
      ]
    ]
  }

  @journeys %Spark.Dsl.Section{
    name: :journeys,
    top_level?: true,
    describe: "The journeys this module declares.",
    entities: [@journey]
  }

  use Spark.Dsl.Extension,
    sections: [@journeys],
    transformers: [AshJourneys.Transformers.ResolveApps],
    verifiers: [
      AshJourneys.Verifiers.VerifyHosts,
      AshJourneys.Verifiers.VerifyJourney,
      AshJourneys.Verifiers.VerifyReferences
    ]
end

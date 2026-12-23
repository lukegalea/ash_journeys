defmodule AshJourneys.Ir do
  @moduledoc """
  The journey IR: a declared journey as plain JSON data, and its content hash.

  Every projection (the runner, the run manifest, the lock, exported pages, in-app
  help) reads the IR rather than the DSL structs, and the hash names exactly the
  declaration a run proved. The IR is JSON already: string keys, and only strings,
  numbers, booleans, `nil`, lists and maps as values, so
  `ir |> Jason.encode!() |> Jason.decode!() == ir`.

  ## The hash

  `hash/1` is the SHA-256, as lowercase hex, of the RFC 8785 (JCS) canonical JSON of
  the IR (`canonical_json/1`). Canonical JSON sorts every object's keys, so the hash
  does not depend on the order options or keyword entries were written in, and
  anyone holding the same declaration can recompute it. Any change to what the
  journey declares, including its narration, gives a different hash. Source
  locations and the declaring module's name are not part of the IR, so moving a
  journey without changing it keeps its hash.

  ## Shape (format 1)

      %{
        "format" => 1,
        "id" => "revoke_a_leavers_access",
        "version" => 1,
        "kind" => "how_to",
        "title" => "…", "goal" => "…", "outcome" => "…",
        "locales" => ["en", "fr"],
        "metadata" => %{"controls" => ["CC6.2"]},
        "personas" => [%{"name" => "admin", "role" => "tenant_admin"}],
        "world" => %{
          "packs" => ["offboarding"],
          "bind" => %{"leaver" => ["user", "leaver"]},
          "clock" => "2026-03-02T09:00:00Z",
          "timestamps" => %{"leaver" => %{"created_on" => 1800}}
        },
        "steps" => [
          %{
            "name" => "deactivate",
            "as" => "admin",
            "surface" => "users",
            "body" => [
              %{"type" => "row_action", "id" => "people.deactivate", "on" => "leaver",
                "confirm" => true, "surface" => "users"},
              %{"type" => "figure", "name" => "confirm", "frame" => %{"type" => "dialog"},
                "highlight" => nil, "mask" => %{}},
              %{"type" => "expect",
                "trace" => [%{"type" => "handle_event"},
                            %{"type" => "ash_action", "action" => "deactivate"}],
                "one_correlation" => true, "audit" => true, "record" => nil,
                "lands_on" => nil}
            ],
            "narration" => [
              %{"type" => "say", "text" => "Choose %{action} and confirm.",
                "bindings" => %{"action" => %{"type" => "row_action",
                                              "id" => "people.deactivate",
                                              "surface" => "users"}}},
              %{"type" => "note", "kind" => "warning", "text" => "…"}
            ]
          }
        ]
      }

  A step's `surface` is the surface its persona is on when it acts: the last surface
  the step opens, or else the one the persona was left on by an earlier step (its
  last `open`, or the surface it `lands_on`). Row actions, table frames and
  row-action labels resolve against it, so the IR names the surface for each.
  Offsets in `timestamps` are seconds after `clock`.

  ## Forms, rows and what a page shows

  These node types came after the first journeys were approved. Each is a node of
  its own, so a journey that uses none of them has exactly the IR, and the hash, it
  had before they existed. Every one names the surface it acts on.

      %{"type" => "fill", "form" => "form.create",
        "values" => %{"name" => "Platform"}, "surface" => "teams"}
      %{"type" => "next_step", "form" => "form.create", "surface" => "teams"}
      %{"type" => "back", "form" => "form.create", "surface" => "teams"}
      %{"type" => "submit", "form" => "form.create", "as" => "team", "surface" => "teams"}
      %{"type" => "open_row", "table" => "teams", "on" => "team", "surface" => "teams"}
      %{"type" => "search", "table" => "teams", "text" => "Plat", "surface" => "teams"}
      %{"type" => "shows", "surface" => "teams",
        "shows" => [%{"type" => "section", "section" => "all"},
                    %{"type" => "field", "in" => "form.update", "field" => "name"}]}

  ## Anchors

  The step kinds that act through an `AshA2ui.Manifest` anchor came later still,
  each a node of its own naming the anchor's id:

      %{"type" => "primary_action", "anchor" => "teams.primary_action", "on" => "team",
        "surface" => "teams"}
      %{"type" => "reveal", "anchor" => "teams.reveal.sites", "on" => "team",
        "surface" => "teams"}
      %{"type" => "select_card", "anchor" => "teams.card.late", "surface" => "teams"}
      %{"type" => "tab", "anchor" => "teams.tab.archived", "surface" => "teams"}
      %{"type" => "sort", "anchor" => "teams.sort.name", "direction" => "desc",
        "surface" => "teams"}
      %{"type" => "page", "anchor" => "teams.page", "to" => "next", "surface" => "teams"}
      %{"type" => "back", "to" => "teams", "anchor" => "teams.history",
        "surface" => "team"}

  A `back` that walks a stepped form keeps its `"form"` node; one that goes back
  in the browser names the surface it goes back `"to"` instead, and leaves its
  persona there, as `lands_on` does.

  An `expect` with `shows:` becomes an `expect` node for the rest of what it
  expects (none when it expects nothing else) followed by a `shows` node. A figure
  frames a form or a section as `%{"type" => "form", "form" => id, "surface" => …}`
  or `%{"type" => "section", "section" => id, "surface" => …}`, and the `ui/1`
  bindings they add are `%{"type" => "field", "in" => form_or_section, "field" =>
  name}`, `%{"type" => "step", "form" => form, "step" => step}`, `%{"type" =>
  "primary_action", "table" => table}` and `%{"type" => "section", "section" =>
  id}`, each with its `"surface"`.

  ## Purposes

  A journey's purposes (`AshJourneys.Purpose`) are in the IR only when they are not
  the default, `[:docs]`, as `"purpose"`: strings, in the order `:docs`,
  `:acceptance`, `:regression`, whatever order the declaration wrote them in.

      "purpose" => ["acceptance", "regression"]

  A journey whose purposes do not include `:docs` may name no `kind`, and then its
  IR has no `"kind"`. A documentation journey always names one, so every IR made
  before purposes existed is made the same now, byte for byte.

  ## Pending

  A pending journey (`AshJourneys.Pending`) has its reason in the IR as
  `"pending"`; a journey that is not pending has no `"pending"`, so its IR, and its
  hash, are what they were before `pending` existed.

      "pending" => "needs archived records in the demo world"

  The reason is part of the hash. A pending journey is never run or approved, so
  no evidence ever names a pending hash, and removing `pending` gives the hash of
  the journey as it now declares itself, which is what a run must then prove.

  ## Apps

  A module may walk more than one app (`use AshJourneys.Journeys, apps: …`). A
  step records the app it walks as `"app"` only when it is not the module's
  default app, so a journey on one app has the IR, and the hash, it had before
  apps existed. Each persona is on one surface per app: a step's `surface` is the
  one its persona is on in the step's app.

      %{"name" => "edit", "as" => "admin", "app" => "second", "surface" => "item", …}

  An `open` that names bindings for the surface's address records them:

      %{"type" => "open", "surface" => "item", "bindings" => %{"item" => "item"}}

  Steps on an app addressed by a DOM manifest (`AshJourneys.Anchors.Dom`) name its
  anchors:

      %{"type" => "click", "anchor" => "items.save", "surface" => "item"}
      %{"type" => "fill", "anchor" => "item.title", "with" => "Renewed", "surface" => "item"}
      %{"type" => "select", "anchor" => "item.status", "option" => "done", "surface" => "item"}

  An `await` is a node of its own on any app:

      %{"type" => "await", "kind" => "item", "binding" => "item", "within" => 5000}

  An `expect` with `text:`, `row:` or `request:` adds nodes after the expect node,
  and after its `shows` and `task` nodes, in that order: one `text` node per
  anchor, one `row` node, and one `request` node per request.

      %{"type" => "text", "anchor" => "item.title", "text" => "Renewed", "surface" => "item"}
      %{"type" => "row", "anchor" => "items.row", "on" => "item", "text" => ["Renewed"],
        "surface" => "items"}
      %{"type" => "request", "protocol" => "graphql", "operation" => "UpdateItem",
        "operation_type" => "mutation"}
      %{"type" => "request", "protocol" => "http", "method" => "PATCH",
        "route" => "/api/items/:id"}

  ## Pinned acts

  A `press` is a node of its own naming the act and the surface that pins it. `"on"`
  is the binding whose record the act runs on, `nil` when it runs on the page's own
  record. `"values"` (the prompt's field values) is present only when the step gives
  some. An `expect refused: true` adds `"refused" => true` to its expect node, and
  no other expect has the key, so every IR made before either existed is unchanged.

      %{"type" => "press", "act" => "approve", "on" => "proposal", "confirm" => false,
        "surface" => "review"}

  A `ui({:press, act})` binding is `%{"type" => "press", "act" => "approve",
  "surface" => "review"}`.

  ## Process tasks

  An `expect` with `task:` adds a `task` node after the expect node (and after its
  `shows` node, when it has one), the same way:

      %{"type" => "task", "process" => "accounts.offboard", "task" => "Review",
        "state" => "waiting", "subject" => "leaver"}
  """

  alias AshJourneys.Dsl.{
    Await,
    Back,
    Click,
    Expect,
    Fill,
    Figure,
    Journey,
    NextStep,
    Note,
    Open,
    OpenRow,
    Page,
    PrimaryAction,
    Press,
    Reveal,
    RowAction,
    Say,
    Search,
    Select,
    SelectCard,
    Sort,
    Step,
    Submit,
    Tab,
    World
  }

  alias AshJourneys.{Purpose, Ui}

  @format 1

  @offset_seconds %{second: 1, minute: 60, hour: 3_600, day: 86_400}

  @typedoc "A journey's IR: JSON data with string keys."
  @type t :: %{String.t() => term()}

  @doc "The IR format version, bumped on any change to the IR's shape."
  @spec format() :: pos_integer()
  def format, do: @format

  @doc "The IR of a declared journey."
  @spec build(Journey.t()) :: t()
  def build(%Journey{} = journey) do
    %{
      "format" => @format,
      "id" => Atom.to_string(journey.name),
      "version" => journey.version,
      "title" => journey.title,
      "goal" => journey.goal,
      "outcome" => journey.outcome,
      "locales" => Enum.map(journey.locales, &Atom.to_string/1),
      "metadata" => json_object(journey.metadata),
      "personas" =>
        Enum.map(journey.personas, &%{"name" => string(&1.name), "role" => string(&1.role)}),
      "world" => world(journey.world),
      "steps" => Enum.map(step_surfaces(journey), fn {step, surface} -> step(step, surface) end)
    }
    |> put_present("kind", journey.kind && Atom.to_string(journey.kind))
    |> put_present("purpose", Purpose.ir(journey.purpose))
    |> put_present("pending", journey.pending)
  end

  # Purposes, and a kind, came after the first journeys were approved: each is in the
  # IR only when the journey has one that is not the default, so the IR of every
  # journey approved before them is unchanged.
  defp put_present(ir, _key, nil), do: ir
  defp put_present(ir, key, value), do: Map.put(ir, key, value)

  @doc "The RFC 8785 canonical JSON of an IR."
  @spec canonical_json(t()) :: String.t()
  def canonical_json(ir), do: Jcs.encode(ir)

  @doc "The SHA-256 of the IR's canonical JSON, as lowercase hex."
  @spec hash(t()) :: String.t()
  def hash(ir), do: :crypto.hash(:sha256, canonical_json(ir)) |> Base.encode16(case: :lower)

  @doc """
  Each step of a journey with the surface its persona is on in the step's app when
  it acts (see the moduledoc), or `nil` when the persona has opened none there.
  """
  @spec step_surfaces(Journey.t()) :: [{Step.t(), atom() | nil}]
  def step_surfaces(%Journey{steps: steps}) do
    {pairs, _on} =
      Enum.map_reduce(steps, %{}, fn %Step{as: persona, body: body} = step, on ->
        persona = {persona, step.app}
        opened = for %Open{surface: surface} <- body, do: surface

        landed =
          for entity <- body, surface = lands_on(entity), surface != nil, do: surface

        surface = List.last(opened, Map.get(on, persona))
        {{step, surface}, Map.put(on, persona, List.last(landed, surface))}
      end)

    pairs
  end

  # Where an entity leaves its persona: an `expect lands_on:`, or a `back` in the
  # browser to its `to`.
  defp lands_on(%Expect{lands_on: surface}), do: surface
  defp lands_on(%Back{form: nil, to: surface}), do: surface
  defp lands_on(_entity), do: nil

  @doc "An offset declared in `world timestamps:`, in seconds."
  @spec offset_seconds({integer(), atom()}) :: integer()
  def offset_seconds({amount, unit}), do: amount * Map.fetch!(@offset_seconds, unit)

  @doc """
  A metadata value as JSON data: atoms become strings and keyword lists objects.
  Raises `ArgumentError` for anything with no JSON form (a tuple, a struct, a pid).
  """
  @spec json(term()) :: term()
  def json(value) when is_nil(value) or is_boolean(value) or is_binary(value), do: value
  def json(value) when is_number(value), do: value
  def json(value) when is_atom(value), do: Atom.to_string(value)

  def json([{key, _} | _] = list) when is_atom(key) do
    if Keyword.keyword?(list), do: json_object(list), else: Enum.map(list, &json/1)
  end

  def json(list) when is_list(list), do: Enum.map(list, &json/1)

  def json(%{__struct__: struct}),
    do: raise(ArgumentError, "a #{inspect(struct)} has no JSON form; write its JSON data")

  def json(map) when is_map(map), do: json_object(map)
  def json(other), do: raise(ArgumentError, "#{inspect(other)} has no JSON form")

  defp json_object(entries) do
    Map.new(entries, fn
      {key, value} when is_atom(key) or is_binary(key) ->
        {to_string(key), json(value)}

      {key, _value} ->
        raise ArgumentError, "a key must be an atom or a string, got #{inspect(key)}"
    end)
  end

  defp world(nil), do: nil

  defp world(%World{} = world) do
    %{
      "packs" => Enum.map(world.packs, &Atom.to_string/1),
      "bind" =>
        Map.new(world.bind, fn {name, {kind, key}} ->
          {string(name), [string(kind), string(key)]}
        end),
      "clock" => world.clock && DateTime.to_iso8601(world.clock),
      "timestamps" =>
        Map.new(world.timestamps, fn {name, pins} ->
          {string(name),
           Map.new(pins, fn {attr, offset} -> {string(attr), offset_seconds(offset)} end)}
        end)
    }
  end

  defp step(%Step{} = step, surface) do
    %{
      "name" => string(step.name),
      "as" => string(step.as),
      "surface" => string(surface),
      "body" => Enum.flat_map(step.body, &body(&1, surface)),
      "narration" => Enum.map(step.narration, &narration(&1, surface))
    }
    |> put_present("app", string(step.app))
  end

  # Each body entity is one node, except an `expect` with `shows` or `task`, which
  # are nodes of their own after it (and the only ones when it expects nothing
  # else), so an expect node serializes as it did before either existed.
  defp body(%Expect{shows: shows, task: task} = expect, on)
       when shows != [] or task != nil or expect.text != [] or expect.row != nil or
              expect.request != [] do
    rest = if expected?(expect), do: [expect_node(expect)], else: []

    shown =
      if shows == [],
        do: [],
        else: [
          %{"type" => "shows", "shows" => Enum.map(shows, &shown/1), "surface" => string(on)}
        ]

    rest ++
      shown ++
      task_node(expect) ++
      Enum.map(expect.text, &text_node(&1, on)) ++
      row_node(expect.row, on) ++ Enum.map(expect.request, &request_node/1)
  end

  defp body(entity, on), do: [node(entity, on)]

  defp expected?(%Expect{} = e),
    do:
      e.trace != [] or e.record != nil or e.lands_on != nil or e.one_correlation or e.audit or
        e.refused

  defp node(%Open{surface: surface, bindings: bindings}, _on) do
    open = %{"type" => "open", "surface" => string(surface)}

    if bindings == [],
      do: open,
      else: Map.put(open, "bindings", Map.new(bindings, fn {k, v} -> {string(k), string(v)} end))
  end

  defp node(%RowAction{} = action, on) do
    %{
      "type" => "row_action",
      "id" => action.id,
      "on" => string(action.on),
      "confirm" => action.confirm,
      "surface" => string(on)
    }
  end

  defp node(%Press{} = press, on) do
    %{
      "type" => "press",
      "act" => string(press.act),
      "on" => string(press.on),
      "confirm" => press.confirm,
      "surface" => string(on)
    }
    |> put_present("values", if(press.values != [], do: json_object(press.values)))
  end

  defp node(%Fill{form: nil, anchor: anchor, with: value}, on),
    do: %{"type" => "fill", "anchor" => anchor, "with" => json(value), "surface" => string(on)}

  defp node(%Click{anchor: anchor}, on),
    do: %{"type" => "click", "anchor" => anchor, "surface" => string(on)}

  defp node(%Select{anchor: anchor, option: option}, on),
    do: %{"type" => "select", "anchor" => anchor, "option" => option, "surface" => string(on)}

  defp node(%Await{visible: {kind, binding}, within: within}, _on),
    do: %{
      "type" => "await",
      "kind" => string(kind),
      "binding" => string(binding),
      "within" => within
    }

  defp node(%Fill{form: form, values: values}, on),
    do: %{
      "type" => "fill",
      "form" => form,
      "values" => json_object(values),
      "surface" => string(on)
    }

  defp node(%Submit{form: form, as: as}, on),
    do: %{"type" => "submit", "form" => form, "as" => string(as), "surface" => string(on)}

  defp node(%NextStep{form: form}, on),
    do: %{"type" => "next_step", "form" => form, "surface" => string(on)}

  defp node(%Back{form: nil, to: to, anchor: anchor}, on),
    do: %{"type" => "back", "to" => string(to), "anchor" => anchor, "surface" => string(on)}

  defp node(%Back{form: form}, on),
    do: %{"type" => "back", "form" => form, "surface" => string(on)}

  defp node(%PrimaryAction{anchor: anchor, on: binding}, on),
    do: %{
      "type" => "primary_action",
      "anchor" => anchor,
      "on" => string(binding),
      "surface" => string(on)
    }

  defp node(%Reveal{anchor: anchor, on: binding}, on),
    do: %{
      "type" => "reveal",
      "anchor" => anchor,
      "on" => string(binding),
      "surface" => string(on)
    }

  defp node(%SelectCard{anchor: anchor}, on),
    do: %{"type" => "select_card", "anchor" => anchor, "surface" => string(on)}

  defp node(%Tab{anchor: anchor}, on),
    do: %{"type" => "tab", "anchor" => anchor, "surface" => string(on)}

  defp node(%Sort{anchor: anchor, direction: direction}, on),
    do: %{
      "type" => "sort",
      "anchor" => anchor,
      "direction" => string(direction),
      "surface" => string(on)
    }

  defp node(%Page{anchor: anchor, to: to}, on),
    do: %{"type" => "page", "anchor" => anchor, "to" => string(to), "surface" => string(on)}

  defp node(%OpenRow{table: table, on: binding}, on),
    do: %{
      "type" => "open_row",
      "table" => table,
      "on" => string(binding),
      "surface" => string(on)
    }

  defp node(%Search{table: table, text: text}, on),
    do: %{"type" => "search", "table" => table, "text" => text, "surface" => string(on)}

  defp node(%Figure{} = figure, on) do
    %{
      "type" => "figure",
      "name" => string(figure.name),
      "frame" => frame(figure.frame, on),
      "highlight" => highlight(figure.highlight),
      "mask" => Map.new(figure.mask, &mask/1)
    }
  end

  defp node(%Expect{} = expect, _on), do: expect_node(expect)

  defp expect_node(%Expect{} = expect) do
    %{
      "type" => "expect",
      "trace" => Enum.map(expect.trace, &trace/1),
      "one_correlation" => expect.one_correlation,
      "audit" => expect.audit,
      "record" => record(expect.record),
      "lands_on" => string(expect.lands_on)
    }
    |> put_present("refused", if(expect.refused, do: true))
  end

  defp task_node(%Expect{task: nil}), do: []

  defp task_node(%Expect{task: {process, task, state}, subject: binding}) do
    [
      %{
        "type" => "task",
        "process" => process,
        "task" => task,
        "state" => string(state),
        "subject" => string(binding)
      }
    ]
  end

  defp text_node({anchor, text}, on),
    do: %{"type" => "text", "anchor" => anchor, "text" => text, "surface" => string(on)}

  defp row_node(nil, _on), do: []

  defp row_node({anchor, opts}, on) do
    [
      %{
        "type" => "row",
        "anchor" => anchor,
        "on" => string(Keyword.get(opts, :on)),
        "text" => List.wrap(Keyword.get(opts, :text, [])),
        "surface" => string(on)
      }
    ]
  end

  defp request_node({:graphql, operation, type}),
    do: %{
      "type" => "request",
      "protocol" => "graphql",
      "operation" => operation,
      "operation_type" => string(type)
    }

  defp request_node({:http, method, route}),
    do: %{
      "type" => "request",
      "protocol" => "http",
      "method" => method |> string() |> String.upcase(),
      "route" => route
    }

  defp shown({:section, id}), do: %{"type" => "section", "section" => id}

  defp shown({:field, container, name}),
    do: %{"type" => "field", "in" => container, "field" => string(name)}

  defp narration(%Say{text: text, bindings: bindings}, on) do
    %{
      "type" => "say",
      "text" => text,
      "bindings" => Map.new(bindings, fn {name, ref} -> {string(name), ui(ref, on)} end)
    }
  end

  defp narration(%Note{kind: kind, text: text}, _on),
    do: %{"type" => "note", "kind" => string(kind), "text" => text}

  defp frame(kind, _on) when kind in [:page, :dialog], do: %{"type" => string(kind)}

  defp frame({:table, table}, on),
    do: %{"type" => "table", "table" => table, "surface" => string(on)}

  defp frame({:row, binding}, _on), do: %{"type" => "row", "binding" => string(binding)}

  defp frame({:form, form}, on), do: %{"type" => "form", "form" => form, "surface" => string(on)}

  defp frame({:section, section}, on),
    do: %{"type" => "section", "section" => section, "surface" => string(on)}

  defp highlight(nil), do: nil
  defp highlight({:row, binding}), do: %{"type" => "row", "binding" => string(binding)}

  defp mask({region, opts}) when is_list(opts),
    do: {string(region), %{"width" => Keyword.get(opts, :width)}}

  defp mask(region), do: {string(region), %{"width" => nil}}

  defp trace({:ash_action, action}), do: %{"type" => "ash_action", "action" => string(action)}
  defp trace(kind), do: %{"type" => string(kind)}

  defp record(nil), do: nil

  defp record({binding, attributes}),
    do: %{"binding" => string(binding), "attributes" => json_object(attributes)}

  defp ui(%Ui{target: {:row_action, id}}, on),
    do: %{"type" => "row_action", "id" => id, "surface" => string(on)}

  defp ui(%Ui{target: {:press, act}}, on),
    do: %{"type" => "press", "act" => string(act), "surface" => string(on)}

  defp ui(%Ui{target: {:field, container, name}}, on),
    do: %{"type" => "field", "in" => container, "field" => string(name), "surface" => string(on)}

  defp ui(%Ui{target: {:step, form, step}}, on),
    do: %{"type" => "step", "form" => form, "step" => step, "surface" => string(on)}

  defp ui(%Ui{target: {:primary_action, table}}, on),
    do: %{"type" => "primary_action", "table" => table, "surface" => string(on)}

  defp ui(%Ui{target: {:section, section}}, on),
    do: %{"type" => "section", "section" => section, "surface" => string(on)}

  defp ui(%Ui{target: surface}, _on), do: %{"type" => "surface", "surface" => string(surface)}
  defp ui(other, _on), do: json(other)

  defp string(nil), do: nil
  defp string(value) when is_atom(value), do: Atom.to_string(value)
  defp string(value) when is_binary(value), do: value
end

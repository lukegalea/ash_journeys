defmodule AshJourneys.Preflight do
  @moduledoc """
  The start-of-run check: what a journey's declaration claims that only the
  surfaces as a run will render them can confirm. A runner calls `check/3` before
  the first step and does not start a journey that fails it.

  Whether a row action asks for confirmation depends on how its surface renders
  (`AshA2ui.Manifest`'s `confirm` is `:destructive` only on the admin catalog), so
  it is checked here with the options the run renders with, not at compile time:

    * a row action declared `confirm: true` must ask for confirmation, and one that
      asks must be declared `confirm: true`;
    * a figure with `frame: :dialog` must follow a row action that asks for
      confirmation in the same step.

  So is what only some catalogs draw:

    * every section a step frames, expects to see or names with `ui/1`, and the
      fields of those sections, are drawn;
    * every table whose primary action a step names with `ui/1` draws one;
    * every act a step presses is pinned by the page as the run renders it (the
      basic catalog draws no pinned acts), and asks for the confirmation the step
      declares;
    * every anchor a step acts through (`AshA2ui.Manifest`'s `anchors`) is in the
      manifest as the run renders it.

  And so is how the journey walks its forms, per persona, from one step to the
  next (an `open` starts the persona afresh):

    * a create form opens from a control the run draws, and an edit form from the
      Edit control of a table the persona has opened a row of with `open_row`, so
      the form edits that row's record;
    * a stepped form's steps are walked in order: each field is filled while its
      step is the current one, `next_step` never passes the last step nor `back`
      the first, and `submit` comes on the last step;
    * a create form is submitted with every field it requires filled (a field
      with a default is not required).

  `check_world/4` is the part that needs the seeded world, so a runner calls it
  once the world is seeded (`AshJourneys.World.seed/2`) and before the first step.
  Each row action and form submit whose Ash action is a state-machine transition
  (`AshStateMachine`, an optional dependency) must be allowed from the state its
  record is in: a world binding starts in the state the seed gave it, a record a
  create form binds (`submit … as:`) in one of the machine's initial states, and
  each transition the journey takes before moves it on to the states it enters.
  A record whose state is unknown fails the check, never passes it.
  """

  alias AshJourneys.Dsl.{Back, Expect, Figure, Fill, NextStep, Open, OpenRow, RowAction}
  alias AshJourneys.Dsl.{Page, PrimaryAction, Press, Reveal, SelectCard, Sort, Tab}
  alias AshJourneys.Dsl.{Say, Step, Submit}
  alias AshJourneys.{Info, Ir, SurfaceLookup, Transitions, Ui}

  @doc """
  Checks journey `name` of `module` against its surfaces' manifests, built with
  `manifest_opts` (`:catalog`, `:locale`, …, as the run renders them).
  """
  @spec check(module(), atom(), keyword()) :: :ok | {:error, [String.t()]}
  def check(module, name, manifest_opts \\ []) do
    module
    |> a2ui_steps(name)
    |> Enum.flat_map(fn {registry, steps} ->
      Enum.flat_map(steps, &step(registry, manifest_opts, &1)) ++
        forms(registry, manifest_opts, steps)
    end)
    |> Enum.uniq()
    |> case do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  @doc """
  Checks the state-machine transitions journey `name` of `module` takes against the
  seeded world: `bindings` is what `AshJourneys.World.seed/2` returned (binding name
  to record), and `manifest_opts` are `check/3`'s.
  """
  @spec check_world(module(), atom(), %{atom() => term()}, keyword()) ::
          :ok | {:error, [String.t()]}
  def check_world(module, name, bindings, manifest_opts \\ []) do
    module
    |> a2ui_steps(name)
    |> Enum.flat_map(fn {registry, steps} -> Enum.map(steps, &{registry, &1}) end)
    |> Enum.flat_map_reduce(%{states: %{}, rows: %{}}, fn {registry, {%Step{} = step, surface}},
                                                          acc ->
      at = %{
        registry: registry,
        opts: manifest_opts,
        surface: surface,
        step: step.name,
        bindings: bindings
      }

      {errors, {states, rows}} =
        Enum.flat_map_reduce(
          step.body,
          {acc.states, Map.get(acc.rows, step.as, %{})},
          &transition(at, &1, &2)
        )

      {errors, %{states: states, rows: Map.put(acc.rows, step.as, rows)}}
    end)
    |> case do
      {[], _acc} -> :ok
      {errors, _acc} -> {:error, errors}
    end
  end

  # The steps on each app drawn with A2UI, with that app's registry, in the order of
  # the default app first. Steps on any other app have no A2UI manifest to check.
  defp a2ui_steps(module, name) do
    apps = Info.apps(module)
    default = Info.default_app(module)

    module
    |> Info.journey!(name)
    |> Ir.step_surfaces()
    |> Enum.filter(fn {%Step{app: app}, _surface} ->
      AshJourneys.App.a2ui?(apps[app || default])
    end)
    |> Enum.group_by(fn {%Step{app: app}, _surface} -> app end)
    |> Enum.sort_by(fn {app, _steps} -> app != nil end)
    |> Enum.map(fn {app, steps} -> {Info.surface_registry(module, app), steps} end)
  end

  defp step(registry, opts, {%Step{name: name, body: body}, surface} = pair) do
    {errors, _asked} =
      Enum.flat_map_reduce(body, nil, fn
        %RowAction{} = action, _asked ->
          case lookup(registry, surface, action.id, opts) do
            {:ok, %{confirm: confirm}} -> {confirm(name, action, confirm), confirm}
            {:error, message} -> {["step #{inspect(name)}: #{message}"], nil}
          end

        %Press{} = press, _asked ->
          case pinned_act(registry, surface, press.act, opts) do
            {:ok, %{} = act} ->
              confirm = Map.get(act, :confirm)
              {confirm(name, press, confirm), confirm}

            {:error, message} ->
              {["step #{inspect(name)}: #{message}"], nil}
          end

        %Figure{frame: :dialog, name: figure}, nil ->
          {[
             """
             step #{inspect(name)}: figure #{inspect(figure)} frames a dialog, but no row action \
             before it asks for confirmation on this surface\
             """
           ], nil}

        _entity, asked ->
          {[], asked}
      end)

    errors ++ drawn(registry, opts, pair) ++ anchors(registry, opts, pair)
  end

  # Each anchor a step acts through is in the manifest as the run renders it: the
  # admin catalog draws sort, page and reveal anchors that the basic one does not.
  defp anchors(registry, opts, {%Step{name: name, body: body}, surface}) do
    for entity <- body,
        {on, anchor, kind} <- anchored(entity, surface),
        problem = absent_anchor(registry, opts, on, anchor, kind),
        problem != nil,
        do: "step #{inspect(name)}: #{problem}"
  end

  @anchored [PrimaryAction, Reveal, SelectCard, Tab, Sort, Page]

  defp anchored(%Back{form: nil, to: to, anchor: anchor}, _surface) when is_binary(anchor),
    do: [{to, anchor, :history}]

  defp anchored(%entity{anchor: anchor}, surface) when entity in @anchored do
    name = entity |> Module.split() |> List.last() |> Macro.underscore() |> String.to_atom()
    [{surface, anchor, Map.fetch!(AshJourneys.Dsl.anchored_kinds(), name)}]
  end

  defp anchored(_entity, _surface), do: []

  defp absent_anchor(registry, opts, surface, anchor, kind) do
    with {:ok, manifest} <- SurfaceLookup.manifest(registry, surface, opts),
         {:ok, _anchor} <- SurfaceLookup.anchor(manifest, anchor, kind, surface) do
      nil
    else
      {:error, message} -> "#{message} on this catalog"
    end
  end

  defp lookup(registry, surface, id, opts) do
    with {:ok, manifest} <- SurfaceLookup.manifest(registry, surface, opts) do
      SurfaceLookup.row_action(manifest, id, surface)
    end
  end

  defp pinned_act(registry, surface, name, opts) do
    with {:ok, manifest} <- SurfaceLookup.manifest(registry, surface, opts) do
      SurfaceLookup.pinned_act(manifest, name, surface)
    end
  end

  defp confirm(_step, %Press{confirm: true}, confirm) when confirm != nil, do: []
  defp confirm(_step, %Press{confirm: false}, nil), do: []

  defp confirm(step, %Press{confirm: true, act: act}, nil) do
    [
      "step #{inspect(step)}: act #{inspect(act)} is declared confirm: true, but asks for no confirmation"
    ]
  end

  defp confirm(step, %Press{confirm: false, act: act}, confirm) do
    [
      "step #{inspect(step)}: act #{inspect(act)} asks for confirmation (#{confirm}); declare it confirm: true"
    ]
  end

  defp confirm(_step, %RowAction{confirm: true}, confirm) when confirm != nil, do: []
  defp confirm(_step, %RowAction{confirm: false}, nil), do: []

  defp confirm(step, %RowAction{confirm: true, id: id}, nil) do
    [
      "step #{inspect(step)}: row action #{inspect(id)} is declared confirm: true, but asks for no confirmation"
    ]
  end

  defp confirm(step, %RowAction{confirm: false, id: id}, confirm) do
    [
      "step #{inspect(step)}: row action #{inspect(id)} asks for confirmation (#{confirm}); declare it confirm: true"
    ]
  end

  # --- what only some catalogs draw ---------------------------------------------

  defp drawn(registry, opts, {%Step{name: name} = step, surface}) do
    case catalog_drawn(step) do
      [] ->
        []

      needed ->
        case SurfaceLookup.manifest(registry, surface, opts) do
          {:ok, manifest} ->
            for need <- Enum.uniq(needed),
                problem = undrawn(manifest, need, surface),
                problem != nil,
                do: "step #{inspect(name)}: #{problem}"

          {:error, message} ->
            ["step #{inspect(name)}: #{message}"]
        end
    end
  end

  defp catalog_drawn(%Step{body: body, narration: narration}) do
    framed = for %Figure{frame: {:section, id}} <- body, do: {:section, id}

    shown =
      for %Expect{shows: shows} <- body,
          shown <- shows,
          do: shown

    named =
      for %Say{bindings: bindings} <- narration,
          {_name, %Ui{target: target}} <- bindings,
          is_tuple(target) and elem(target, 0) in [:primary_action, :press, :section, :field],
          do: target

    framed ++ shown ++ named
  end

  defp undrawn(manifest, {:section, id}, surface) do
    case SurfaceLookup.section(manifest, id, surface) do
      {:ok, _section} -> nil
      {:error, _} -> "section #{inspect(id)} is not drawn on this catalog"
    end
  end

  # A form's fields are drawn on every catalog; a section's only where it is.
  defp undrawn(manifest, {:field, container, name}, surface) do
    case SurfaceLookup.form(manifest, container, surface) do
      {:ok, _form} -> nil
      {:error, _} -> undrawn_section_field(manifest, container, name, surface)
    end
  end

  defp undrawn(manifest, {:press, act}, surface) do
    case SurfaceLookup.pinned_act(manifest, act, surface) do
      {:ok, _act} -> nil
      {:error, message} -> message
    end
  end

  defp undrawn(manifest, {:primary_action, table}, surface) do
    case SurfaceLookup.table(manifest, table, surface) do
      {:ok, %{primary_action: %{}}} -> nil
      {:ok, _table} -> "table #{inspect(table)} draws no primary action on this catalog"
      {:error, message} -> message
    end
  end

  defp undrawn_section_field(manifest, section, name, surface) do
    with {:ok, section} <- SurfaceLookup.section(manifest, section, surface),
         {:ok, _field} <- SurfaceLookup.field(section, name) do
      nil
    else
      {:error, _} ->
        "field #{inspect(name)} of section #{inspect(section)} is not drawn on this catalog"
    end
  end

  # --- forms --------------------------------------------------------------------

  # Walks the journey's steps with each persona's state: the row it opened in each
  # table, and each form it has open (its current step and the fields filled).
  defp forms(registry, opts, steps) do
    steps
    |> Enum.flat_map_reduce(%{}, fn {%Step{} = step, surface}, personas ->
      at = %{registry: registry, opts: opts, surface: surface, step: step.name}
      state = Map.get(personas, step.as, fresh())

      {errors, state} =
        Enum.flat_map_reduce(step.body, state, fn entity, state -> walk(at, entity, state) end)

      {errors, Map.put(personas, step.as, state)}
    end)
    |> elem(0)
  end

  defp fresh, do: %{rows: %{}, forms: %{}}

  defp walk(_at, %Open{}, _state), do: {[], fresh()}

  defp walk(_at, %OpenRow{table: table, on: binding}, state),
    do: {[], put_in(state, [:rows, table], binding)}

  # Browser history leaves the page: the persona's open forms and rows go with it.
  defp walk(_at, %Back{form: nil}, _state), do: {[], fresh()}

  defp walk(at, %entity{form: id} = item, state)
       when entity in [Fill, NextStep, Back, Submit] do
    with {:ok, manifest} <- SurfaceLookup.manifest(at.registry, at.surface, at.opts),
         {:ok, form} <- SurfaceLookup.form(manifest, id, at.surface),
         {:ok, open} <- opened(form, state) do
      {problems, open} = form_step(form, item, open)

      forms =
        if entity == Submit, do: Map.delete(state.forms, id), else: Map.put(state.forms, id, open)

      {Enum.map(problems, &err(at, &1)), %{state | forms: forms}}
    else
      {:error, message} -> {[err(at, message)], state}
    end
  end

  defp walk(_at, _entity, state), do: {[], state}

  # The form as the persona has it open, opening it first when it is not.
  defp opened(%{id: id} = form, %{forms: forms, rows: rows}) do
    cond do
      Map.has_key?(forms, id) ->
        {:ok, forms[id]}

      form.mode == :create and form.open_selector == nil ->
        {:error, "form #{inspect(id)}: nothing on this catalog draws the control that opens it"}

      form.mode == :update and form.table == nil ->
        {:error,
         "form #{inspect(id)}: no table on this catalog draws the Edit control that opens it"}

      form.mode == :update and not Map.has_key?(rows, form.table) ->
        {:error,
         "form #{inspect(id)} edits a row of table #{inspect(form.table)}; " <>
           "open that row with open_row before using the form"}

      true ->
        {:ok, %{at: 0, filled: MapSet.new()}}
    end
  end

  defp form_step(form, %Fill{values: values}, open) do
    names = Keyword.keys(values)
    problems = if form.steps == [], do: [], else: Enum.flat_map(names, &off_step(form, open, &1))
    {problems, %{open | filled: MapSet.union(open.filled, MapSet.new(names))}}
  end

  defp form_step(%{steps: steps} = form, %NextStep{}, %{at: at} = open) do
    if at + 1 < length(steps),
      do: {[], %{open | at: at + 1}},
      else:
        {["next_step on form #{inspect(form.id)} from its last step #{current(form, open)}"],
         open}
  end

  defp form_step(form, %Back{}, %{at: at} = open) do
    if at > 0,
      do: {[], %{open | at: at - 1}},
      else:
        {["back on form #{inspect(form.id)} from its first step #{current(form, open)}"], open}
  end

  defp form_step(form, %Submit{}, open) do
    last = length(form.steps) - 1

    early =
      if form.steps != [] and open.at != last,
        do: [
          "submit on form #{inspect(form.id)} on step #{current(form, open)}, " <>
            "before its last step #{inspect(Enum.at(form.steps, last).id)}"
        ],
        else: []

    required =
      for %{name: name, required: true} <- form.fields,
          form.mode == :create,
          name not in open.filled,
          do: name

    unfilled =
      if required == [],
        do: [],
        else: [
          "submit on form #{inspect(form.id)} without filling the fields it requires: " <>
            Enum.map_join(required, ", ", &inspect/1)
        ]

    {early ++ unfilled, open}
  end

  defp off_step(form, open, name) do
    case Enum.find(form.steps, &(name in &1.fields)) do
      nil ->
        ["fill on form #{inspect(form.id)}: #{inspect(name)} is on none of its steps"]

      %{id: id} ->
        if id == Enum.at(form.steps, open.at).id,
          do: [],
          else: [
            "fill on form #{inspect(form.id)}: #{inspect(name)} is on step #{inspect(id)}, " <>
              "but the form is on step #{current(form, open)}"
          ]
    end
  end

  defp current(form, open), do: inspect(Enum.at(form.steps, open.at).id)

  # --- transitions ----------------------------------------------------------------

  # Walks the journey with the states each binding's record may be in (filled in
  # from the seeded world the first time a transition needs one) and, per persona,
  # the binding whose row it last opened in each table (an edit form's record).
  defp transition(_at, %Open{}, {states, _rows}), do: {[], {states, %{}}}

  defp transition(_at, %OpenRow{table: table, on: binding}, {states, rows}),
    do: {[], {states, Map.put(rows, table, binding)}}

  defp transition(at, %RowAction{id: id, on: binding}, {states, rows}) do
    case lookup(at.registry, at.surface, id, at.opts) do
      {:ok, action} ->
        {errors, states} =
          take(
            at,
            "row action #{inspect(id)}",
            action.resource,
            action.ash_action,
            binding,
            states
          )

        {errors, {states, rows}}

      {:error, message} ->
        {[err(at, message)], {states, rows}}
    end
  end

  # An act that runs on a record the page is not about is a transition of that
  # record; the page's own record is not a binding, so its state is not followed.
  defp transition(at, %Press{act: name, on: binding}, {states, rows}) when binding != nil do
    with {:ok, manifest} <- SurfaceLookup.manifest(at.registry, at.surface, at.opts),
         {:ok, act} <- SurfaceLookup.pinned_act(manifest, name, at.surface) do
      {errors, states} =
        take(at, "act #{inspect(name)}", manifest.resource, act.ash_action, binding, states)

      {errors, {states, rows}}
    else
      {:error, message} -> {[err(at, message)], {states, rows}}
    end
  end

  defp transition(at, %Submit{form: id, as: as}, {states, rows}) do
    with {:ok, manifest} <- SurfaceLookup.manifest(at.registry, at.surface, at.opts),
         {:ok, form} <- SurfaceLookup.form(manifest, id, at.surface) do
      {errors, states} = submitted(at, form, as, rows, states)
      {errors, {states, rows}}
    else
      {:error, message} -> {[err(at, message)], {states, rows}}
    end
  end

  defp transition(_at, _entity, acc), do: {[], acc}

  defp submitted(_at, %{mode: :create} = form, as, _rows, states) do
    if as != nil and Transitions.state_machine?(form.resource),
      do: {[], Map.put(states, as, Transitions.initial_states(form.resource))},
      else: {[], states}
  end

  defp submitted(at, form, as, rows, states) do
    what = "form #{inspect(form.id)}"

    case Map.fetch(rows, form.table) do
      {:ok, subject} ->
        {errors, states} = take(at, what, form.resource, form.ash_action, subject, states)

        if as != nil and Map.has_key?(states, subject),
          do: {errors, Map.put(states, as, states[subject])},
          else: {errors, states}

      :error ->
        if Transitions.transitions(form.resource, form.ash_action) == [],
          do: {[], states},
          else:
            {[
               err(
                 at,
                 "#{what} runs the transition #{name(form.resource, form.ash_action)}, " <>
                   "but no row of table #{inspect(form.table)} is open, so its record is unknown"
               )
             ], states}
    end
  end

  # The transition `action` of `resource` takes on `binding`'s record: allowed from
  # every state the record may be in, after which it is in one of those it enters.
  defp take(at, what, resource, action, binding, states) do
    case Transitions.transitions(resource, action) do
      [] ->
        {[], states}

      transitions ->
        runs = "#{what} runs the transition #{name(resource, action)}"

        case current(at, resource, binding, states) do
          {:ok, current} ->
            leaves = fn state -> Enum.filter(transitions, &(state in &1.from)) end

            case Enum.reject(current, &(leaves.(&1) != [])) do
              [] ->
                to = for state <- current, t <- leaves.(state), to <- t.to, uniq: true, do: to
                {[], Map.put(states, binding, Enum.sort(to))}

              stuck ->
                from = for t <- transitions, from <- t.from, uniq: true, do: from

                {[
                   err(
                     at,
                     "#{runs}, which does not leave #{Enum.map_join(stuck, " or ", &inspect/1)}, " <>
                       "the state #{inspect(binding)} is in; it leaves #{inspect(Enum.sort(from))}"
                   )
                 ], states}
            end

          {:error, message} ->
            {[err(at, "#{runs}, but #{inspect(binding)}'s state is unknown: #{message}")], states}
        end
    end
  end

  defp current(at, resource, binding, states) do
    case Map.fetch(states, binding) do
      {:ok, current} ->
        {:ok, current}

      :error ->
        case Map.fetch(at.bindings, binding) do
          {:ok, record} ->
            with {:ok, state} <- Transitions.state(resource, record), do: {:ok, [state]}

          :error ->
            {:error, "the seeded world binds no record to it"}
        end
    end
  end

  defp name(resource, action), do: "#{inspect(resource)}.#{action}"

  defp err(at, message), do: "step #{inspect(at.step)}: #{message}"
end

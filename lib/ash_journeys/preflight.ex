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
    * every table whose primary action a step names with `ui/1` draws one.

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
  """

  alias AshJourneys.Dsl.{Back, Expect, Figure, Fill, NextStep, Open, OpenRow, RowAction}
  alias AshJourneys.Dsl.{Say, Step, Submit}
  alias AshJourneys.{Info, Ir, SurfaceLookup, Ui}

  @doc """
  Checks journey `name` of `module` against its surfaces' manifests, built with
  `manifest_opts` (`:catalog`, `:locale`, …, as the run renders them).
  """
  @spec check(module(), atom(), keyword()) :: :ok | {:error, [String.t()]}
  def check(module, name, manifest_opts \\ []) do
    registry = Info.surface_registry(module)
    steps = module |> Info.journey!(name) |> Ir.step_surfaces()

    (Enum.flat_map(steps, &step(registry, manifest_opts, &1)) ++
       forms(registry, manifest_opts, steps))
    |> case do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  defp step(registry, opts, {%Step{name: name, body: body}, surface} = pair) do
    {errors, _asked} =
      Enum.flat_map_reduce(body, nil, fn
        %RowAction{} = action, _asked ->
          case lookup(registry, surface, action.id, opts) do
            {:ok, %{confirm: confirm}} -> {confirm(name, action, confirm), confirm}
            {:error, message} -> {["step #{inspect(name)}: #{message}"], nil}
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

    errors ++ drawn(registry, opts, pair)
  end

  defp lookup(registry, surface, id, opts) do
    with {:ok, manifest} <- SurfaceLookup.manifest(registry, surface, opts) do
      SurfaceLookup.row_action(manifest, id, surface)
    end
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
          is_tuple(target) and elem(target, 0) in [:primary_action, :section, :field],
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

  defp err(at, message), do: "step #{inspect(at.step)}: #{message}"
end

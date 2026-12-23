defmodule AshJourneys.Anchors.A2ui do
  @moduledoc """
  The anchor provider of an app drawn with A2UI (`AshJourneys.AnchorProvider`),
  and the one an app has when it names none. It takes no options.

  It checks every reference a step makes to the app against the app's
  `AshJourneys.SurfaceRegistry` and the `AshA2ui.Manifest` of the surface the
  step's persona is on:

    * each surface it opens, lands on or names with `ui/1` is in the registry;
    * each row action it performs or names with `ui({:row_action, id})`, and each
      table it frames, is in the manifest of the surface the step's persona is on
      (`AshJourneys.Ir.step_surfaces/1`);
    * each pinned act it presses, or names with `ui({:press, act})`, is in the
      manifest's `pinned_acts`; the confirmation the act asks for is the one the step
      declares, and each prompt field it fills is one the act asks for, with each
      required field given a value that casts;
    * each anchor a step acts through (`primary_action`, `reveal`, `select_card`,
      `tab`, `sort`, `page`, and `back to: …, anchor: …`, on its `to` surface) is
      in the `anchors` of that manifest as the surface declares it, and is of the
      kind the step needs (`AshJourneys.Dsl.anchored_kinds/0`); an unknown anchor,
      or one of another kind, is an error naming both;
    * each form it fills, walks or submits, each table it opens a row of or
      searches, each section and field it expects to see or frames, and each
      field, step, primary action and section it names with `ui/1`, is in that
      manifest as the surface declares it (`AshJourneys.SurfaceLookup.declared/2`),
      and every `fill` value casts to the input of the form's Ash action it fills;
    * each `{:ash_action, name}` in a trace is an action of the resource the step's
      first row action or submitted form runs on, or else of the surface's resource;
    * each process task it expects (`expect task:`) is a user task of a process in
      the host's `AshJourneys.ProcessRegistry`, compiled by ash_bpmn
      (`AshBpmn.Compiler`). Without ash_bpmn loaded, naming a task is an error.

  Whether the catalog a run renders draws a section or a primary action is checked
  when the run starts (`AshJourneys.Preflight`), not here.
  """

  @behaviour AshJourneys.AnchorProvider

  alias AshJourneys.Dsl.{
    Back,
    Expect,
    Figure,
    Fill,
    NextStep,
    Open,
    OpenRow,
    Page,
    PrimaryAction,
    Press,
    Reveal,
    RowAction,
    Say,
    Search,
    SelectCard,
    Sort,
    Step,
    Submit,
    Tab
  }

  alias AshJourneys.{ProcessLookup, SurfaceLookup, Ui}
  alias AshJourneys.Verifiers.Errors

  @step_kinds [
    :open,
    :row_action,
    :press,
    :fill_form,
    :next_step,
    :back,
    :submit,
    :open_row,
    :search,
    :primary_action,
    :reveal,
    :select_card,
    :tab,
    :sort,
    :page,
    :figure,
    :figure_frame,
    :await,
    :expect_trace,
    :expect_record,
    :expect_lands_on,
    :expect_shows,
    :expect_task,
    :expect_request,
    :expect_refused,
    :label
  ]

  @impl true
  def init([], _context), do: {:ok, nil}

  def init(opts, _context),
    do: {:error, "takes no options, got #{inspect(Keyword.keys(opts))}"}

  @impl true
  def step_kinds(_state), do: @step_kinds

  @impl true
  def verify_step(%Step{} = step, at, _state) do
    resource = resource(at, step)

    Enum.flat_map(step.body, &body(at, &1, resource)) ++
      Enum.flat_map(step.narration, &narration(at, &1))
  end

  defp body(at, %Open{surface: surface} = open, _resource), do: surface(at, open, surface)

  defp body(at, %RowAction{id: id} = action, _resource) do
    case row_action(at, id) do
      {:ok, _action} ->
        []

      {:error, message} ->
        [classify(at, action, [{:row_action, id}], "row action #{inspect(id)}: #{message}")]
    end
  end

  defp body(at, %Press{act: act} = press, _resource) do
    declared(at, press, "press #{inspect(act)}", [{:pinned_act, act}], fn manifest ->
      with {:ok, act} <- SurfaceLookup.pinned_act(manifest, act, at.surface),
           do: prompt(at, press, act)
    end)
  end

  defp body(at, %Figure{frame: {:table, table}} = figure, _resource) do
    with {:ok, manifest} <- SurfaceLookup.manifest(at.registry, at.surface, []),
         ids = Enum.map(manifest.tables, & &1.id),
         false <- table in ids do
      [
        classify(
          at,
          figure,
          [{:table, table}],
          "surface #{inspect(at.surface)} has no table #{inspect(table)} (it has #{inspect(ids)})"
        )
      ]
    else
      true ->
        []

      {:error, message} ->
        [
          classify(
            at,
            figure,
            [{:table, table}],
            "figure #{inspect(figure.name)} frames table #{inspect(table)}: #{message}"
          )
        ]
    end
  end

  defp body(at, %Figure{frame: {kind, id}} = figure, _resource) when kind in [:form, :section] do
    lookup = if kind == :form, do: &SurfaceLookup.form/3, else: &SurfaceLookup.section/3
    what = "figure #{inspect(figure.name)} frames #{kind} #{inspect(id)}"

    declared(at, figure, what, [{kind, id}], fn m ->
      with {:ok, _} <- lookup.(m, id, at.surface), do: []
    end)
  end

  defp body(at, %Fill{form: form, values: values} = fill, _resource) do
    declared(at, fill, "fill #{inspect(form)}", [{:form, form}], fn manifest ->
      with {:ok, form} <- SurfaceLookup.form(manifest, form, at.surface) do
        Enum.flat_map(values, fn {name, value} ->
          case fill_value(form, name, value) do
            :ok ->
              []

            {:error, message} ->
              [
                classify(
                  at,
                  fill,
                  [{:field, form.id, name}],
                  "fill #{inspect(form.id)}: #{message}"
                )
              ]
          end
        end)
      end
    end)
  end

  defp body(at, %Submit{form: form} = submit, _resource) do
    declared(at, submit, "submit #{inspect(form)}", [{:form, form}], fn manifest ->
      with {:ok, _form} <- SurfaceLookup.form(manifest, form, at.surface), do: []
    end)
  end

  defp body(at, %Back{form: nil, to: to, anchor: anchor} = back, _resource)
       when is_atom(to) and to != nil and is_binary(anchor) do
    case surface(at, back, to) do
      [] -> anchored(%{at | surface: to}, back, "back to #{inspect(to)}", anchor, :history)
      errors -> errors
    end
  end

  # A `back` with neither a form nor both `to` and `anchor` is VerifyJourney's error.
  defp body(_at, %Back{form: nil}, _resource), do: []

  defp body(at, %entity{anchor: anchor} = step, _resource)
       when entity in [PrimaryAction, Reveal, SelectCard, Tab, Sort, Page] do
    name = entity |> Module.split() |> List.last() |> Macro.underscore()
    kind = Map.fetch!(AshJourneys.Dsl.anchored_kinds(), String.to_existing_atom(name))
    anchored(at, step, name, anchor, kind)
  end

  defp body(at, %entity{form: form} = walk, _resource) when entity in [NextStep, Back] do
    what = if entity == NextStep, do: "next_step", else: "back"

    declared(at, walk, "#{what} #{inspect(form)}", [{:form, form}], fn manifest ->
      case SurfaceLookup.form(manifest, form, at.surface) do
        {:ok, %{steps: []}} ->
          {:error, "the form has no steps; #{what} walks a stepped form"}

        {:ok, _form} ->
          []

        error ->
          error
      end
    end)
  end

  defp body(at, %OpenRow{table: table} = open_row, _resource) do
    declared(at, open_row, "open_row #{inspect(table)}", [{:table, table}], fn manifest ->
      with {:ok, _table} <- SurfaceLookup.table(manifest, table, at.surface), do: []
    end)
  end

  defp body(at, %Search{table: table} = search, _resource) do
    declared(at, search, "search #{inspect(table)}", [{:table, table}], fn manifest ->
      case SurfaceLookup.table(manifest, table, at.surface) do
        {:ok, %{search: nil}} ->
          {:error, "the table has no search box; give its query `search_fields`"}

        {:ok, _table} ->
          []

        error ->
          error
      end
    end)
  end

  defp body(at, %Expect{} = expect, resource) do
    landed = if expect.lands_on, do: surface(at, expect, expect.lands_on), else: []

    actions =
      for {:ash_action, name} <- expect.trace,
          message = ash_action(resource, name),
          message != nil,
          do: err(at, expect, message)

    shows =
      Enum.flat_map(expect.shows, fn shown ->
        declared(
          at,
          expect,
          "expect shows #{inspect(shown)}",
          refs(shown),
          &shown(&1, shown, at.surface)
        )
      end)

    landed ++ actions ++ shows ++ task(at, expect)
  end

  defp body(_at, _figure, _resource), do: []

  # What the act asks for first, and what the step gives it: a `confirm` that
  # matches, a value for each prompt field the step names, a value for each field
  # that is required.
  defp prompt(at, %Press{} = press, act) do
    asked = Map.get(act, :confirm)
    fields = Map.get(act, :prompt_fields, [])
    given = Keyword.keys(press.values)
    unknown = given -- Enum.map(fields, & &1.name)
    missing = for %{required: true, name: name} <- fields, name not in given, do: name

    Enum.concat([
      confirmation(at, press, asked),
      for(
        name <- unknown,
        do:
          err(
            at,
            press,
            "press #{inspect(act.name)}: the prompt has no field #{inspect(name)} (it has #{inspect(Enum.map(fields, & &1.name))})"
          )
      ),
      for(
        name <- missing,
        do:
          err(
            at,
            press,
            "press #{inspect(act.name)}: the prompt needs a value for #{inspect(name)}; give it in `values:`"
          )
      ),
      for(
        {name, value} <- press.values,
        field = Enum.find(fields, &(&1.name == name)),
        field != nil,
        reason = prompt_value(field, value),
        do: err(at, press, "press #{inspect(act.name)}: #{reason}")
      )
    ])
  end

  defp confirmation(_at, %Press{confirm: true}, asked) when asked != nil, do: []
  defp confirmation(_at, %Press{confirm: false}, nil), do: []

  defp confirmation(at, %Press{confirm: true} = press, nil),
    do: [
      err(
        at,
        press,
        "press #{inspect(press.act)} is declared confirm: true, but asks for no confirmation"
      )
    ]

  defp confirmation(at, %Press{confirm: false} = press, asked),
    do: [
      err(
        at,
        press,
        "press #{inspect(press.act)} asks for confirmation (#{asked}); declare it confirm: true"
      )
    ]

  defp prompt_value(%{name: name, type: type}, value) when is_atom(type) and type != nil do
    case Ash.Type.cast_input(Ash.Type.get_type(type), value, []) do
      {:ok, _value} ->
        nil

      _error ->
        "#{inspect(value)} does not cast to the prompt field #{inspect(name)} (#{inspect(type)})"
    end
  end

  defp prompt_value(_field, _value), do: nil

  defp task(_at, %Expect{task: nil}), do: []

  defp task(at, %Expect{task: {process, task, _state}} = expect) do
    case ProcessLookup.user_task(at.processes, process, task) do
      :ok -> []
      {:error, message} -> [err(at, expect, "expect task #{inspect(task)}: #{message}")]
    end
  end

  defp shown(manifest, {:section, id}, surface) do
    with {:ok, _} <- SurfaceLookup.section(manifest, id, surface), do: []
  end

  defp shown(manifest, {:field, container, name}, surface) do
    with {:ok, container} <- SurfaceLookup.container(manifest, container, surface),
         {:ok, _field} <- SurfaceLookup.field(container, name),
         do: []
  end

  # The anchor a step acts through is on the surface's declared manifest, and of
  # the kind the step needs.
  defp anchored(at, entity, what, anchor, kind) do
    declared(at, entity, "#{what} #{inspect(anchor)}", [{:anchor, anchor}], fn manifest ->
      with {:ok, _anchor} <- SurfaceLookup.anchor(manifest, anchor, kind, at.surface), do: []
    end)
  end

  # Runs `check` on the surface's declared manifest: a list of problems already
  # located, or `{:error, message}` to locate on `entity` after `what`, a blocker
  # when one of `refs` (what the check needs) is not declared.
  defp declared(at, entity, what, refs, check) do
    result =
      with {:ok, manifest} <- SurfaceLookup.declared(at.registry, at.surface),
           do: check.(manifest)

    case result do
      {:error, message} -> [classify(at, entity, refs, "#{what}: #{message}")]
      problems -> problems
    end
  end

  # The error `message` about `entity`, or a blocker carrying it when the first of
  # `refs` the host does not declare is missing: the surface itself, then each ref
  # in order (a form or section before its field, a table before its primary action).
  defp classify(at, entity, refs, message) do
    error = err(at, entity, message)

    case Enum.find_value(refs, &absent(at, &1)) do
      nil ->
        error

      {kind, id, surface} ->
        {:blocker, %{kind: kind, id: id, surface: surface, step: at.step, message: message},
         error}
    end
  end

  # What `ref` needs that the host does not declare, as `{kind, id, surface}`, or nil.
  # A surface that is not an A2UI one, or a step with no surface open, is an error,
  # never a blocker.
  defp absent(at, {:surface, id}),
    do: if(SurfaceLookup.known?(at.registry, id), do: nil, else: {:surface, id, nil})

  defp absent(%{surface: nil}, _ref), do: nil

  defp absent(at, ref) do
    if SurfaceLookup.known?(at.registry, at.surface) do
      case SurfaceLookup.declared(at.registry, at.surface) do
        {:ok, manifest} -> if declares?(manifest, ref), do: nil, else: missing(ref, at.surface)
        {:error, _message} -> nil
      end
    else
      {:surface, at.surface, nil}
    end
  end

  defp missing({:container, id}, surface), do: {:form_or_section, id, surface}
  defp missing({:field, container, name}, surface), do: {:field, {container, name}, surface}
  defp missing({:step, form, step}, surface), do: {:step, {form, step}, surface}
  defp missing({kind, id}, surface), do: {kind, id, surface}

  defp declares?(manifest, {:row_action, id}), do: has?(manifest.row_actions, id)

  defp declares?(manifest, {:pinned_act, name}) do
    case Map.get(manifest, :pinned_acts) do
      %{actions: actions} -> Enum.any?(actions, &(&1.name == name))
      _none -> false
    end
  end

  defp declares?(manifest, {:table, id}), do: has?(manifest.tables, id)
  defp declares?(manifest, {:form, id}), do: has?(manifest.forms, id)
  defp declares?(manifest, {:section, id}), do: has?(manifest.sections, id)

  defp declares?(manifest, {:container, id}),
    do: has?(manifest.forms, id) or has?(manifest.sections, id)

  defp declares?(manifest, {:field, container, name}) do
    case Enum.find(manifest.forms ++ manifest.sections, &(&1.id == container)) do
      nil -> false
      %{fields: fields} -> Enum.any?(fields, &(&1.name == name))
    end
  end

  defp declares?(manifest, {:step, form, step}) do
    case Enum.find(manifest.forms, &(&1.id == form)) do
      nil -> false
      %{steps: steps} -> has?(steps, step)
    end
  end

  defp declares?(manifest, {:primary_action, table}) do
    case Enum.find(manifest.tables, &(&1.id == table)) do
      nil -> false
      table -> table.primary_action != nil
    end
  end

  # An anchor of another kind is declared, and the error says so. A manifest from
  # an ash_a2ui older than its `anchors` cannot say: that is an error too.
  defp declares?(manifest, {:anchor, id}) do
    case Map.fetch(manifest, :anchors) do
      {:ok, anchors} -> has?(anchors, id)
      :error -> true
    end
  end

  defp has?(items, id), do: Enum.any?(items, &(&1.id == id))

  defp refs({:section, id}), do: [{:section, id}]
  defp refs({:field, container, name}), do: [{:container, container}, {:field, container, name}]

  # A fill value must be one of the form's fields, which an action input backs, and
  # cast to that input's type within its constraints.
  defp fill_value(form, name, value) do
    with {:ok, field} <- SurfaceLookup.field(form, name),
         {:ok, input} <- input(form, field) do
      cast(input, value)
    end
  end

  defp input(form, %{type: nil, name: name}),
    do:
      {:error,
       "#{inspect(name)} is shown read-only; #{inspect(form.ash_action)} takes no such input"}

  defp input(form, %{name: name}) do
    action = Ash.Resource.Info.action(form.resource, form.ash_action)

    input =
      Enum.find(action.arguments, &(&1.name == name)) ||
        Ash.Resource.Info.attribute(form.resource, name)

    {:ok,
     %{
       name: name,
       action: "#{inspect(form.resource)}.#{form.ash_action}",
       type: Ash.Type.get_type(input.type),
       constraints: input.constraints || []
     }}
  end

  defp cast(input, value) do
    with {:ok, cast} <- cast_input(input, value),
         {:ok, _value} <- constrained(input, cast) do
      :ok
    else
      {:error, reason} ->
        constraints = if input.constraints == [], do: "", else: " #{inspect(input.constraints)}"

        {:error,
         "#{inspect(value)} does not cast to #{inspect(input.name)}: the input " <>
           "#{inspect(input.name)} of #{input.action} is #{inspect(input.type)}#{constraints}" <>
           reason}
    end
  end

  defp cast_input(input, value) do
    case Ash.Type.cast_input(input.type, value, input.constraints) do
      {:ok, cast} -> {:ok, cast}
      {:error, error} -> {:error, " (" <> describe(error) <> ")"}
      :error -> {:error, ""}
    end
  end

  defp constrained(input, value) do
    case Ash.Type.apply_constraints(input.type, value, input.constraints) do
      {:ok, value} -> {:ok, value}
      {:error, error} -> {:error, " (" <> describe(error) <> ")"}
      :error -> {:error, ""}
    end
  end

  # Ash.Type errors: a message, a keyword list of `message:` and its `%{vars}`, or a
  # list of either.
  defp describe(message) when is_binary(message), do: message

  defp describe(error) when is_map(error) and not is_struct(error),
    do: describe(Map.to_list(error))

  defp describe([{key, _value} | _] = error) when is_atom(key) do
    message = Keyword.get(error, :message, inspect(error))
    vars = Keyword.get(error, :vars, Keyword.delete(error, :message))

    Enum.reduce(vars, to_string(message), fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", to_string(value))
    end)
  end

  defp describe(errors) when is_list(errors), do: Enum.map_join(errors, "; ", &describe/1)
  defp describe(%{__exception__: true} = error), do: Exception.message(error)
  defp describe(other), do: inspect(other)

  defp narration(at, %Say{bindings: bindings} = say) do
    Enum.flat_map(bindings, fn
      {_name, %Ui{target: {:row_action, id}}} ->
        case row_action(at, id) do
          {:ok, _action} ->
            []

          {:error, message} ->
            [
              classify(
                at,
                say,
                [{:row_action, id}],
                "ui({:row_action, #{inspect(id)}}): #{message}"
              )
            ]
        end

      {_name, %Ui{target: {:press, act}}} ->
        declared(
          at,
          say,
          "ui({:press, #{inspect(act)}})",
          [{:pinned_act, act}],
          &with({:ok, _act} <- SurfaceLookup.pinned_act(&1, act, at.surface), do: [])
        )

      {_name, %Ui{target: target}} when is_tuple(target) ->
        declared(
          at,
          say,
          "ui(#{inspect(target)})",
          label_refs(target),
          &label_target(&1, target, at.surface)
        )

      {_name, %Ui{target: surface}} ->
        surface(at, say, surface)

      _other ->
        []
    end)
  end

  defp narration(_at, _note), do: []

  defp label_refs({:step, form, step}), do: [{:form, form}, {:step, form, step}]
  defp label_refs({:primary_action, table}), do: [{:table, table}, {:primary_action, table}]
  defp label_refs(target), do: refs(target)

  defp label_target(manifest, {:field, container, name}, surface),
    do: shown(manifest, {:field, container, name}, surface)

  defp label_target(manifest, {:section, id}, surface),
    do: shown(manifest, {:section, id}, surface)

  defp label_target(manifest, {:step, form, step}, surface) do
    with {:ok, form} <- SurfaceLookup.form(manifest, form, surface),
         {:ok, _step} <- SurfaceLookup.step(form, step),
         do: []
  end

  defp label_target(manifest, {:primary_action, table}, surface) do
    case SurfaceLookup.table(manifest, table, surface) do
      {:ok, %{primary_action: nil}} -> {:error, "the table declares no primary action"}
      {:ok, _table} -> []
      error -> error
    end
  end

  defp surface(at, entity, id) do
    if SurfaceLookup.known?(at.registry, id),
      do: [],
      else: [
        classify(
          at,
          entity,
          [{:surface, id}],
          "#{inspect(id)} is not a surface in #{inspect(at.registry)}"
        )
      ]
  end

  defp row_action(at, id) do
    with {:ok, manifest} <- SurfaceLookup.manifest(at.registry, at.surface, []) do
      SurfaceLookup.row_action(manifest, id, at.surface)
    end
  end

  # The resource a step's traced Ash actions are checked against: that of its first
  # row action or submitted form, or else its surface's.
  defp resource(at, %Step{body: body}) do
    case Enum.find(body, &(match?(%RowAction{}, &1) or match?(%Submit{}, &1))) do
      %RowAction{id: id} ->
        case row_action(at, id) do
          {:ok, action} -> action.resource
          {:error, _message} -> :unresolved
        end

      %Submit{form: form} ->
        with {:ok, manifest} <- SurfaceLookup.declared(at.registry, at.surface),
             {:ok, form} <- SurfaceLookup.form(manifest, form, at.surface) do
          form.resource
        else
          {:error, _message} -> :unresolved
        end

      nil ->
        case SurfaceLookup.manifest(at.registry, at.surface, []) do
          {:ok, manifest} ->
            manifest.resource

          # An unknown surface is reported where it is opened.
          {:error, message} ->
            if at.surface != nil and not SurfaceLookup.known?(at.registry, at.surface),
              do: :unresolved,
              else: {:none, message}
        end
    end
  end

  # An unresolved row action or form is already reported against itself.
  defp ash_action(:unresolved, _name), do: nil

  defp ash_action({:none, message}, name),
    do:
      "trace names Ash action #{inspect(name)}, but there is no resource to check it on: #{message}"

  defp ash_action(resource, name) do
    if Ash.Resource.Info.action(resource, name),
      do: nil,
      else: "trace names Ash action #{inspect(name)}, which #{inspect(resource)} does not have"
  end

  defp err(at, entity, message), do: Errors.error(at.dsl, entity, at.path, message)
end

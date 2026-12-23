defmodule AshJourneys.Verifiers.VerifyJourney do
  @moduledoc """
  Checks each journey on its own terms, without asking the host:

    * journey names are unique in the module, locales are given, and the metadata is
      JSON data;
    * its purposes (`AshJourneys.Purpose`) are known, given, and each given once,
      and a documentation journey (`:docs` among them) names its `kind`;
    * a pending journey (`AshJourneys.Pending`) gives a reason that is not blank;
    * persona and step names are unique, and every step's `as:` names a persona;
    * every step of a documentation journey has narration (a `say`), and each
      `say`'s `%{name}` placeholders and its `ui/1` bindings match one to one;
    * a `back` names either a wizard form or, for browser history, both `to:` and
      `anchor:`;
    * every binding a step names (`on:`, `{:row, binding}`, `expect record:`,
      `expect … subject:`) is
      bound by the world or by an earlier `submit … as:`, a `submit` never rebinds
      a name, and every `timestamps` entry pins a bound record against a `clock`;
    * every `fill` value is JSON data;
    * figure names are unique in their step, a `:dialog` frame follows a row
      action declared `confirm: true`, and every mask has a fixed-width box;
    * every `expect` expects something, `one_correlation` and `audit` qualify a
      trace, and `task` and `subject` are given together;
    * every step's `in:` names an app of the module;
    * every anchor a `click`, `fill`, `select`, `expect text:` or `expect row:`
      names is an anchor id or a scoped name (`scope/id`), never a CSS selector,
      whether or not the journey is pending;
    * an `await` waits on a bound record, and the module names a probe
      (`AshJourneys.Probe`) that answers its kind;
    * an `expect row:` names the binding whose row it expects (`on:`) and the texts
      it shows (`text:`), and an `expect request:` names a GraphQL operation or an
      HTTP route (starting with `/`);
    * each binding an `open` names is bound.
  """

  use Spark.Dsl.Verifier

  alias AshJourneys.Dsl.{
    Await,
    Back,
    Click,
    Expect,
    Fill,
    Figure,
    Journey,
    OpenRow,
    PrimaryAction,
    Press,
    Reveal,
    RowAction,
    Open,
    Say,
    Select,
    Step,
    Submit,
    World
  }

  alias AshJourneys.{Info, Ir, Purpose, Ui}
  alias AshJourneys.Verifiers.Errors

  @placeholder ~r/%\{(\w+)\}/
  @css_length ~r/\A\d+(\.\d+)?(px|rem|em|ch)\z/
  # An anchor id, or a scoped name: the test ids of its scope, then its id, joined
  # with `/` (`AshJourneys.Anchors.Dom`).
  @anchor_id ~r/\A(?:[A-Za-z0-9_][A-Za-z0-9_.:-]*\/)*[A-Za-z0-9_][A-Za-z0-9_.:-]*\z/
  @graphql_name ~r/\A[_A-Za-z][_0-9A-Za-z]*\z/

  @impl true
  def verify(dsl_state) do
    journeys = Info.journeys(dsl_state)

    repeated =
      journeys
      |> Enum.group_by(& &1.name)
      |> Enum.flat_map(fn {name, [_first | repeats]} ->
        for journey <- repeats do
          Errors.error(
            dsl_state,
            journey,
            [name],
            "journey #{inspect(name)} is declared more than once"
          )
        end
      end)

    (repeated ++ Enum.flat_map(journeys, &journey(dsl_state, &1)))
    |> Errors.result()
  end

  defp journey(dsl, %Journey{} = journey) do
    personas = MapSet.new(journey.personas, & &1.name)
    bound = bound(journey.world)

    Enum.concat([
      header(dsl, journey),
      duplicates(dsl, journey, journey.personas, "persona"),
      duplicates(dsl, journey, journey.steps, "step"),
      world(dsl, journey, bound),
      journey.steps
      |> Enum.flat_map_reduce(bound, &step(dsl, journey, &1, personas, &2))
      |> elem(0)
    ])
  end

  defp header(dsl, journey) do
    locales =
      if journey.locales == [],
        do: [err(dsl, journey, journey, [], "journey #{inspect(journey.name)} names no locales")],
        else: []

    metadata =
      try do
        Ir.json(journey.metadata)
        []
      rescue
        e in ArgumentError ->
          [err(dsl, journey, journey, [], "metadata must be JSON data: #{Exception.message(e)}")]
      end

    locales ++ metadata ++ purposes(dsl, journey) ++ pending(dsl, journey)
  end

  defp pending(_dsl, %Journey{pending: nil}), do: []

  defp pending(dsl, %Journey{pending: reason} = journey) do
    if String.trim(reason) == "",
      do: [
        err(dsl, journey, journey, [], """
        journey #{inspect(journey.name)} is pending with a blank reason; say what it \
        waits for, as in pending "needs archived records in the world"\
        """)
      ],
      else: []
  end

  defp purposes(dsl, %Journey{purpose: purposes} = journey) do
    known = Purpose.all()
    name = inspect(journey.name)

    empty =
      if purposes == [],
        do: [
          err(dsl, journey, journey, [], """
          journey #{name} declares no purpose; give it one or more of #{inspect(known)}, \
          or leave `purpose` out for the default, [:docs]\
          """)
        ],
        else: []

    unknown =
      for purpose <- Enum.uniq(purposes), purpose not in known do
        err(dsl, journey, journey, [], """
        journey #{name} declares purpose #{inspect(purpose)}, which is not a journey purpose; \
        the purposes are #{inspect(known)}\
        """)
      end

    repeated =
      for {purpose, count} <- Enum.frequencies(purposes), count > 1 do
        err(
          dsl,
          journey,
          journey,
          [],
          "journey #{name} declares purpose #{inspect(purpose)} more than once"
        )
      end

    kindless =
      if docs?(journey) and is_nil(journey.kind),
        do: [
          err(dsl, journey, journey, [], """
          journey #{name} is a documentation journey (its purposes include :docs) and names \
          no kind; give it `kind :how_to` or `kind :tutorial`\
          """)
        ],
        else: []

    empty ++ unknown ++ repeated ++ kindless
  end

  defp docs?(%Journey{purpose: purposes}), do: :docs in purposes

  defp duplicates(dsl, journey, entities, kind) do
    entities
    |> Enum.group_by(& &1.name)
    |> Enum.flat_map(fn
      {_name, [_one]} ->
        []

      {name, [_first | repeats]} ->
        Enum.map(repeats, fn entity ->
          err(dsl, journey, entity, [], "#{kind} #{inspect(name)} is declared more than once")
        end)
    end)
  end

  defp bound(nil), do: MapSet.new()
  defp bound(%World{bind: bind}), do: MapSet.new(bind, fn {name, _ref} -> name end)

  defp world(_dsl, %Journey{world: nil}, _bound), do: []

  defp world(dsl, journey, bound) do
    %World{timestamps: timestamps, clock: clock} = world = journey.world

    unbound =
      for {name, _pins} <- timestamps, name not in bound do
        err(
          dsl,
          journey,
          world,
          [:world],
          "timestamps pins #{inspect(name)}, which `bind` does not bind"
        )
      end

    clockless =
      if timestamps != [] and is_nil(clock),
        do: [
          err(
            dsl,
            journey,
            world,
            [:world],
            "timestamps are offsets from `clock`; give the world a clock"
          )
        ],
        else: []

    unbound ++ clockless
  end

  defp step(dsl, journey, %Step{} = step, personas, bound) do
    path = [:step, step.name]

    apps = Spark.Dsl.Verifier.get_persisted(dsl, :apps, %{})

    app =
      if step.in == nil or Map.has_key?(apps, step.in),
        do: [],
        else: [
          err(dsl, journey, step, path, """
          step #{inspect(step.name)} walks app #{inspect(step.in)}, which is not an app of this \
          module (#{inspect(apps |> Map.keys() |> Enum.sort())})\
          """)
        ]

    persona =
      if step.as in personas,
        do: [],
        else: [
          err(dsl, journey, step, path, """
          step #{inspect(step.name)} is taken as #{inspect(step.as)}, which is not a persona of this \
          journey (#{inspect(MapSet.to_list(personas))})\
          """)
        ]

    narration =
      if not docs?(journey) or Enum.any?(step.narration, &match?(%Say{}, &1)),
        do: [],
        else: [
          err(dsl, journey, step, path, """
          step #{inspect(step.name)} has no narration; give it a `say` that tells the reader what \
          happens (a journey whose purposes include :docs is narrated)\
          """)
        ]

    {body, bound} = body(dsl, journey, path, step.body, bound)

    {Enum.concat([
       app,
       persona,
       narration,
       duplicates(dsl, journey, for(%Figure{} = figure <- step.body, do: figure), "figure"),
       Enum.flat_map(step.narration, &say(dsl, journey, path, &1)),
       body
     ]), bound}
  end

  defp say(dsl, journey, path, %Say{text: text, bindings: bindings} = say) do
    placeholders = @placeholder |> Regex.scan(text, capture: :all_but_first) |> List.flatten()
    placeholders = MapSet.new(placeholders)
    names = MapSet.new(bindings, fn {name, _ref} -> Atom.to_string(name) end)

    unbound =
      for name <- MapSet.difference(placeholders, names) do
        err(dsl, journey, say, path, "say #{inspect(text)} has no binding for %{#{name}}")
      end

    unused =
      for name <- MapSet.difference(names, placeholders) do
        err(dsl, journey, say, path, "say #{inspect(text)} binds #{name}, which it never uses")
      end

    not_ui =
      for {name, ref} <- bindings, not match?(%Ui{}, ref) do
        err(
          dsl,
          journey,
          say,
          path,
          "say binds #{inspect(name)} to #{inspect(ref)}; bind it to ui/1"
        )
      end

    unbound ++ unused ++ not_ui
  end

  defp say(_dsl, _journey, _path, _note), do: []

  # The step's errors, and the bindings after it: those it was given and any its
  # `submit`s bind.
  defp body(dsl, journey, path, body, bound) do
    {errors, {_confirmed?, bound}} =
      Enum.flat_map_reduce(body, {false, bound}, fn entity, {confirmed?, bound} ->
        confirmed? =
          confirmed? or match?(%RowAction{confirm: true}, entity) or
            match?(%Press{confirm: true}, entity)

        errors = entry(dsl, journey, path, entity, bound, confirmed?)
        {errors, {confirmed?, binds(entity, bound)}}
      end)

    {errors, bound}
  end

  defp binds(%Submit{as: name}, bound) when name != nil, do: MapSet.put(bound, name)
  defp binds(_entity, bound), do: bound

  defp entry(dsl, journey, path, %RowAction{} = action, bound, _confirmed?),
    do: binding(dsl, journey, path, action, action.on, bound)

  defp entry(dsl, journey, path, %Press{} = press, bound, _confirmed?) do
    on =
      if press.on == nil,
        do: [],
        else: binding(dsl, journey, path, press, press.on, bound)

    values =
      for {name, value} <- press.values, problem = json_problem(value), problem != nil do
        err(
          dsl,
          journey,
          press,
          path,
          "press #{inspect(press.act)}: the value of #{inspect(name)} must be JSON data: #{problem}"
        )
      end

    on ++ values
  end

  defp entry(dsl, journey, path, %OpenRow{} = open_row, bound, _confirmed?),
    do: binding(dsl, journey, path, open_row, open_row.on, bound)

  defp entry(dsl, journey, path, %entity{on: on} = step, bound, _confirmed?)
       when entity in [PrimaryAction, Reveal],
       do: binding(dsl, journey, path, step, on, bound)

  defp entry(dsl, journey, path, %Back{} = back, _bound, _confirmed?) do
    case back do
      %Back{form: form, to: nil, anchor: nil} when is_binary(form) ->
        []

      %Back{form: nil, to: to, anchor: anchor} when to != nil and is_binary(anchor) ->
        []

      %Back{form: form} when is_binary(form) ->
        [
          err(dsl, journey, back, path, """
          back #{inspect(form)} steps a wizard back; browser history is `back to: surface, \
          anchor: "<table>.history"` without a form, so give one or the other\
          """)
        ]

      %Back{} ->
        [
          err(dsl, journey, back, path, """
          back needs a wizard form (`back "form"`) or, for browser history, both `to:` \
          (the surface it returns to) and `anchor:` (its history anchor)\
          """)
        ]
    end
  end

  defp entry(dsl, journey, path, %Submit{as: name} = submit, bound, _confirmed?) do
    if name != nil and name in bound,
      do: [
        err(dsl, journey, submit, path, """
        submit binds #{inspect(name)}, which is already bound; give the record it \
        submits a name of its own\
        """)
      ],
      else: []
  end

  defp entry(dsl, journey, path, %Fill{form: nil, anchor: anchor} = fill, _bound, _confirmed?) do
    anchor_id(dsl, journey, path, fill, "fill", anchor) ++
      case json_problem(fill.with) do
        nil ->
          []

        problem ->
          [
            err(
              dsl,
              journey,
              fill,
              path,
              "fill #{inspect(anchor)}: `with` must be JSON data: #{problem}"
            )
          ]
      end
  end

  defp entry(dsl, journey, path, %Click{anchor: anchor} = click, _bound, _confirmed?),
    do: anchor_id(dsl, journey, path, click, "click", anchor)

  defp entry(dsl, journey, path, %Select{anchor: anchor} = select, _bound, _confirmed?),
    do: anchor_id(dsl, journey, path, select, "select", anchor)

  defp entry(dsl, journey, path, %Open{bindings: bindings} = open, bound, _confirmed?) do
    Enum.flat_map(bindings, fn
      {_param, name} when is_atom(name) ->
        binding(dsl, journey, path, open, name, bound)

      {param, other} ->
        [
          err(dsl, journey, open, path, """
          open #{inspect(open.surface)}: #{inspect(param)} names a binding, got #{inspect(other)}\
          """)
        ]
    end)
  end

  defp entry(dsl, journey, path, %Await{visible: {kind, name}} = await, bound, _confirmed?) do
    probe = Spark.Dsl.Verifier.get_persisted(dsl, :probe)

    probe_errors =
      cond do
        probe == nil ->
          [
            err(dsl, journey, await, path, """
            await needs a probe; name the host's AshJourneys.Probe with \
            `use AshJourneys.Journeys, probe: …`\
            """)
          ]

        Code.ensure_loaded?(probe) and function_exported?(probe, :kinds, 0) and
            kind not in probe.kinds() ->
          [
            err(dsl, journey, await, path, """
            await visible: #{inspect({kind, name})}: #{inspect(probe)} does not answer for \
            #{inspect(kind)} (it answers for #{inspect(probe.kinds())})\
            """)
          ]

        true ->
          []
      end

    binding(dsl, journey, path, await, name, bound) ++ probe_errors
  end

  defp entry(dsl, journey, path, %Fill{values: values} = fill, _bound, _confirmed?) do
    for {name, value} <- values, problem = json_problem(value), problem != nil do
      err(
        dsl,
        journey,
        fill,
        path,
        "fill #{inspect(name)}: the value must be JSON data: #{problem}"
      )
    end
  end

  defp entry(dsl, journey, path, %Figure{} = figure, bound, confirmed?) do
    rows = for {:row, name} <- [figure.frame, figure.highlight], do: name

    dialog =
      if figure.frame == :dialog and not confirmed?,
        do: [
          err(dsl, journey, figure, path, """
          figure #{inspect(figure.name)} frames a dialog, but no row action before it in this step \
          is declared `confirm: true`\
          """)
        ],
        else: []

    Enum.concat([
      Enum.flat_map(rows, &binding(dsl, journey, path, figure, &1, bound)),
      dialog,
      masks(dsl, journey, path, figure)
    ])
  end

  defp entry(dsl, journey, path, %Expect{} = expect, bound, _confirmed?) do
    nothing =
      if expect.trace == [] and is_nil(expect.record) and is_nil(expect.lands_on) and
           not expect.audit and expect.shows == [] and is_nil(expect.task) and
           expect.text == [] and is_nil(expect.row) and expect.request == [] and
           not expect.refused,
         do: [
           err(
             dsl,
             journey,
             expect,
             path,
             "expect expects nothing; give it a trace, record, lands_on, shows, task, " <>
               "text, row, request or refused"
           )
         ],
         else: []

    qualifiers =
      for option <- [:one_correlation, :audit], Map.fetch!(expect, option), expect.trace == [] do
        err(
          dsl,
          journey,
          expect,
          path,
          "expect #{option}: true qualifies a trace; give it a `trace`"
        )
      end

    record =
      case expect.record do
        {name, _attributes} -> binding(dsl, journey, path, expect, name, bound)
        nil -> []
      end

    texts =
      Enum.flat_map(expect.text, fn {anchor, _text} ->
        anchor_id(dsl, journey, path, expect, "expect text", anchor)
      end)

    Enum.concat([
      nothing,
      refused(dsl, journey, path, expect),
      qualifiers,
      record,
      task(dsl, journey, path, expect, bound),
      texts,
      row(dsl, journey, path, expect, bound),
      Enum.flat_map(expect.request, &request(dsl, journey, path, expect, &1))
    ])
  end

  defp entry(_dsl, _journey, _path, _open, _bound, _confirmed?), do: []

  defp refused(_dsl, _journey, _path, %Expect{refused: false}), do: []

  # A refused step wrote nothing and went nowhere, so it expects none of what a
  # step that worked leaves behind.
  defp refused(dsl, journey, path, %Expect{} = expect) do
    clashes =
      for {what, present?} <- [
            trace: expect.trace != [] or expect.audit or expect.one_correlation,
            record: expect.record != nil,
            lands_on: expect.lands_on != nil,
            task: expect.task != nil
          ],
          present?,
          do: what

    if clashes == [],
      do: [],
      else: [
        err(dsl, journey, expect, path, """
        expect refused: true says nothing was done, so it cannot also expect \
        #{Enum.join(clashes, ", ")}; put those in an expect of their own\
        """)
      ]
  end

  defp task(_dsl, _journey, _path, %Expect{task: nil, subject: nil}, _bound), do: []

  defp task(dsl, journey, path, %Expect{task: nil} = expect, _bound) do
    [
      err(dsl, journey, expect, path, """
      expect subject: #{inspect(expect.subject)} names the subject of a process task; \
      give it `task: {process, task, :waiting | :completed}`\
      """)
    ]
  end

  defp task(dsl, journey, path, %Expect{subject: nil, task: {_, task, _}} = expect, _bound) do
    [
      err(dsl, journey, expect, path, """
      expect task: #{inspect(task)} needs the record whose process instance it is in; \
      give it `subject: binding`\
      """)
    ]
  end

  defp task(dsl, journey, path, %Expect{subject: name} = expect, bound),
    do: binding(dsl, journey, path, expect, name, bound)

  defp row(_dsl, _journey, _path, %Expect{row: nil}, _bound), do: []

  defp row(dsl, journey, path, %Expect{row: {anchor, opts}} = expect, bound) do
    unknown = Keyword.keys(opts) -- [:on, :text]
    text = Keyword.get(opts, :text, [])

    Enum.concat([
      anchor_id(dsl, journey, path, expect, "expect row", anchor),
      if(unknown == [],
        do: [],
        else: [
          err(dsl, journey, expect, path, """
          expect row #{inspect(anchor)} takes `on:` and `text:`, got #{inspect(unknown)}\
          """)
        ]
      ),
      case Keyword.fetch(opts, :on) do
        {:ok, name} when is_atom(name) and name != nil ->
          binding(dsl, journey, path, expect, name, bound)

        _missing ->
          [
            err(dsl, journey, expect, path, """
            expect row #{inspect(anchor)} needs `on: binding`, the record whose row it expects\
            """)
          ]
      end,
      if(is_binary(text) or (is_list(text) and Enum.all?(text, &is_binary/1)),
        do: [],
        else: [
          err(dsl, journey, expect, path, """
          expect row #{inspect(anchor)}: `text:` is a string or a list of strings, \
          got #{inspect(text)}\
          """)
        ]
      )
    ])
  end

  defp request(dsl, journey, path, expect, {:graphql, operation, _type}) do
    if Regex.match?(@graphql_name, operation),
      do: [],
      else: [
        err(dsl, journey, expect, path, """
        expect request: #{inspect(operation)} is not a GraphQL operation name\
        """)
      ]
  end

  defp request(dsl, journey, path, expect, {:http, _method, route}) do
    if String.starts_with?(route, "/") and not String.contains?(route, ["?", "#", " "]),
      do: [],
      else: [
        err(dsl, journey, expect, path, """
        expect request: #{inspect(route)} is not a route; write the path from `/`, with \
        ids as `:id` and no query\
        """)
      ]
  end

  # An anchor of a DOM manifest is named by its id. A CSS selector is an error
  # even in a pending journey: it never becomes an anchor.
  defp anchor_id(dsl, journey, path, entity, what, anchor) do
    if Regex.match?(@anchor_id, anchor),
      do: [],
      else: [
        err(dsl, journey, entity, path, """
        #{what} #{inspect(anchor)} is not an anchor id; name an anchor of the app's DOM \
        manifest (a test id, or a role and translation key), never a CSS selector\
        """)
      ]
  end

  defp json_problem(value) do
    Ir.json(value)
    nil
  rescue
    e in ArgumentError -> Exception.message(e)
  end

  defp masks(dsl, journey, path, %Figure{name: name, mask: masks} = figure) do
    duplicates =
      masks
      |> Enum.map(&region/1)
      |> Enum.frequencies()
      |> Enum.flat_map(fn
        {_region, 1} ->
          []

        {region, _n} ->
          [
            err(
              dsl,
              journey,
              figure,
              path,
              "figure #{inspect(name)} masks #{inspect(region)} twice"
            )
          ]
      end)

    duplicates ++ Enum.flat_map(masks, &mask(dsl, journey, path, figure, &1))
  end

  defp region({region, _opts}), do: region
  defp region(region), do: region

  defp mask(dsl, journey, path, figure, {region, opts}) do
    width = Keyword.get(opts, :width)

    cond do
      Keyword.keys(opts) -- [:width] != [] ->
        [
          err(
            dsl,
            journey,
            figure,
            path,
            "mask #{inspect(region)} takes only `width`, got #{inspect(opts)}"
          )
        ]

      is_binary(width) and width =~ @css_length ->
        []

      true ->
        [no_size(dsl, journey, path, figure, region)]
    end
  end

  defp mask(dsl, journey, path, figure, region), do: [no_size(dsl, journey, path, figure, region)]

  defp no_size(dsl, journey, path, figure, region) do
    err(dsl, journey, figure, path, """
    figure #{inspect(figure.name)} masks #{inspect(region)} without a fixed-width box; a masked \
    value whose width varies still moves the layout around it. Write \
    {#{inspect(region)}, width: "6rem"} (a width in px, rem, em or ch)\
    """)
  end

  defp binding(dsl, journey, path, entity, name, bound) do
    if name in bound,
      do: [],
      else: [
        err(dsl, journey, entity, path, """
        #{inspect(name)} is not bound by the world; bind it with \
        `world bind: [#{name}: {kind, key}]`\
        """)
      ]
  end

  defp err(dsl, journey, entity, path, message),
    do: Errors.error(dsl, entity, [journey.name | path], message)
end

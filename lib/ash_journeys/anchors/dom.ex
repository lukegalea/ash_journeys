defmodule AshJourneys.Anchors.Dom do
  @moduledoc """
  The anchor provider of an app that is not drawn with A2UI
  (`AshJourneys.AnchorProvider`): a JSON manifest of the anchors on its pages,
  read when the journey module compiles.

      apps: [
        main: [surfaces: MyApp.Journeys.Surfaces],
        second: [
          surfaces: MyApp.Journeys.SecondSurfaces,
          anchors: {AshJourneys.Anchors.Dom,
                    manifest: "priv/anchors/second.json",
                    translate: {MyApp.Journeys.SecondNames, :name}}
        ]
      ]

  ## Options

    * `:manifest` (required): the manifest's path, relative to the project root.
      It is an external resource of the journey module, so editing it recompiles
      the module.
    * `:translate`: `{module, function}`, called as `module.function(key, locale)`
      at run time to resolve an anchor's `name_key` to its accessible name in
      `locale`, or `nil` when it has none.
    * `:gettext`: `{backend, domain}`, which resolves a `name_key` as a msgid of
      that Gettext domain instead.

  Without either, an anchor's accessible name is its `names` entry for the
  locale.

  ## The manifest

  The manifest's JSON schema is `priv/schemas/dom-anchors.schema.json` in this
  package (`schema_path/0`):

      {
        "format": 1,
        "source": {"generator": "…", "commit": "…"},
        "anchors": [
          {"id": "nav.items", "role": "link", "name_key": "NAV.ITEMS"}
        ],
        "surfaces": {
          "item": {"anchors": [
            {"id": "item.title", "testid": "item-title", "steps": ["fill", "text"]},
            {"id": "item.save", "role": "button", "name_key": "COMMON.SAVE",
             "names": {"en": "Save", "fr": "Enregistrer"}}
          ]},
          "items": {"anchors": [
            {"id": "items.row", "testid": "item-row", "steps": ["row"],
             "key_attribute": "data-key"}
          ]}
        }
      }

  An anchor is a test id (`testid`), or an ARIA role and its accessible name
  (`role`, with `name_key` and/or `names`). It is never a CSS selector: a journey
  that names one fails compilation. The anchors a surface has are its own and the
  global ones. `steps` says which steps may name an anchor (`click`, `fill`,
  `select`, `text`, `row`); without it, all but `row`. A `row` anchor names each
  row of a list, and `key_attribute` the attribute holding its record's key, which
  `expect row: {anchor, on: binding}` matches.

  ## What it checks

  Each surface a step opens or lands on is in the app's
  `AshJourneys.SurfaceRegistry`; each anchor a `click`, `fill`, `select`,
  `expect text:` or `expect row:` names is on the step's surface and may be named
  by that step. Either missing is a blocker of a pending journey
  (`AshJourneys.Pending`). It supports `open`, `click`, `fill`, `select`, `await`,
  a figure of the page, and `expect` of `record`, `lands_on`, `task`, `text`,
  `row` and `request`.
  """

  @behaviour AshJourneys.AnchorProvider

  alias AshJourneys.Dsl.{Click, Expect, Fill, Open, Say, Select, Step}
  alias AshJourneys.{ProcessLookup, SurfaceLookup, Ui}
  alias AshJourneys.Verifiers.Errors

  @step_kinds [
    :open,
    :click,
    :fill,
    :select,
    :await,
    :figure,
    :expect_record,
    :expect_lands_on,
    :expect_task,
    :expect_text,
    :expect_row,
    :expect_request
  ]

  @uses ~w(click fill select text row)
  @default_uses ~w(click fill select text)
  @anchor_keys ~w(id testid role name_key names steps key_attribute description sources)
  @id ~r/\A[A-Za-z0-9_][A-Za-z0-9_.:-]*\z/

  @doc "The path of the manifest's JSON schema in this package."
  @spec schema_path() :: Path.t()
  def schema_path,
    do: Application.app_dir(:ash_journeys, "priv/schemas/dom-anchors.schema.json")

  @impl true
  def init(opts, _context) do
    with {:ok, path} <- manifest_path(opts),
         {:ok, translate} <- translate(opts),
         {:ok, bytes} <- read(path),
         {:ok, data} <- decode(bytes, path),
         {:ok, global, surfaces} <- manifest(data, path) do
      {:ok,
       %{
         path: Path.expand(path),
         manifest: path,
         global: global,
         surfaces: surfaces,
         translate: translate
       }}
    end
  end

  @impl true
  def external_resources(%{path: path}), do: [path]

  @impl true
  def step_kinds(_state), do: @step_kinds

  @impl true
  def verify_step(%Step{} = step, at, state) do
    Enum.flat_map(step.body, &body(at, state, &1)) ++
      Enum.flat_map(step.narration, &narration(at, &1))
  end

  @impl true
  def locator(state, surface, id, locale) do
    case anchor(state, surface, id) do
      nil ->
        {:error, "no anchor #{inspect(id)} on surface #{inspect(surface)} in #{state.manifest}"}

      %{"testid" => testid} = anchor ->
        {:ok, put_key(%{testid: testid}, anchor)}

      %{"role" => role} = anchor ->
        case name(state, anchor, locale) do
          {:ok, name} -> {:ok, put_key(%{role: role, name: name}, anchor)}
          {:error, message} -> {:error, message}
        end
    end
  end

  @doc """
  The anchor `id` as the manifest declares it (string keys), on `surface` or
  global, or `nil`.
  """
  @spec anchor(map(), atom() | nil, String.t()) :: map() | nil
  def anchor(state, surface, id) do
    on_surface = if surface, do: Map.get(state.surfaces, Atom.to_string(surface), %{}), else: %{}
    Map.get(on_surface, id) || Map.get(state.global, id)
  end

  @doc """
  The ids of the anchors on `surface`, its own and the global ones, sorted.
  """
  @spec anchor_ids(map(), atom() | nil) :: [String.t()]
  def anchor_ids(state, surface) do
    on_surface = if surface, do: Map.get(state.surfaces, Atom.to_string(surface), %{}), else: %{}
    (Map.keys(on_surface) ++ Map.keys(state.global)) |> Enum.uniq() |> Enum.sort()
  end

  defp put_key(locator, %{"key_attribute" => key}), do: Map.put(locator, :key_attribute, key)
  defp put_key(locator, _anchor), do: locator

  defp name(state, anchor, locale) do
    locale = to_string(locale)

    translated =
      case {state.translate, anchor["name_key"]} do
        {_none, nil} -> nil
        {nil, _key} -> nil
        {{:translate, {module, fun}}, key} -> apply(module, fun, [key, locale])
        {{:gettext, {backend, domain}}, key} -> gettext(backend, domain, key, locale)
      end

    case translated || get_in(anchor, ["names", locale]) do
      name when is_binary(name) and name != "" ->
        {:ok, name}

      _none ->
        {:error,
         "anchor #{inspect(anchor["id"])} has no accessible name in #{inspect(locale)}: " <>
           "give it `names` for the locale, or resolve its `name_key`"}
    end
  end

  # Gettext is a dependency of this package; the backend is the host's.
  defp gettext(backend, domain, key, locale) do
    name = Gettext.with_locale(backend, locale, fn -> Gettext.dgettext(backend, domain, key) end)
    if name == key, do: nil, else: name
  end

  defp body(at, _state, %Open{surface: surface} = open), do: surface(at, open, surface)

  defp body(at, state, %Click{anchor: anchor} = click),
    do: anchored(at, state, click, "click", anchor, "click")

  defp body(at, state, %Fill{anchor: anchor} = fill) when is_binary(anchor),
    do: anchored(at, state, fill, "fill", anchor, "fill")

  defp body(at, state, %Select{anchor: anchor} = select),
    do: anchored(at, state, select, "select", anchor, "select")

  defp body(at, state, %Expect{} = expect) do
    landed = if expect.lands_on, do: surface(at, expect, expect.lands_on), else: []

    texts =
      Enum.flat_map(expect.text, fn {anchor, _text} ->
        anchored(at, state, expect, "expect text", anchor, "text")
      end)

    row =
      case expect.row do
        nil -> []
        {anchor, _opts} -> row(at, state, expect, anchor)
      end

    landed ++ texts ++ row ++ task(at, expect)
  end

  defp body(_at, _state, _entity), do: []

  defp row(at, state, expect, anchor) do
    case anchored(at, state, expect, "expect row", anchor, "row") do
      [] ->
        case anchor(state, at.surface, anchor) do
          %{"key_attribute" => _} ->
            []

          _anchor ->
            [
              err(
                at,
                expect,
                "expect row #{inspect(anchor)}: the anchor declares no `key_attribute`, " <>
                  "so no row can be matched to a record"
              )
            ]
        end

      problems ->
        problems
    end
  end

  defp task(_at, %Expect{task: nil}), do: []

  defp task(at, %Expect{task: {process, task, _state}} = expect) do
    case ProcessLookup.user_task(at.processes, process, task) do
      :ok -> []
      {:error, message} -> [err(at, expect, "expect task #{inspect(task)}: #{message}")]
    end
  end

  defp narration(at, %Say{bindings: bindings} = say) do
    Enum.flat_map(bindings, fn
      {_name, %Ui{target: surface}} when is_atom(surface) -> surface(at, say, surface)
      _other -> []
    end)
  end

  defp narration(_at, _note), do: []

  # The anchor is on the step's surface, and `use` may name it.
  defp anchored(at, state, entity, what, id, use) do
    cond do
      at.surface == nil and anchor(state, nil, id) == nil ->
        [
          err(
            at,
            entity,
            "#{what} #{inspect(id)}: its persona has no surface open; `open` one first"
          )
        ]

      at.surface != nil and not SurfaceLookup.known?(at.registry, at.surface) ->
        message =
          "#{what} #{inspect(id)}: #{inspect(at.surface)} is not a surface in #{inspect(at.registry)}"

        [blocker(at, entity, :surface, at.surface, nil, message)]

      true ->
        case anchor(state, at.surface, id) do
          nil ->
            message =
              "#{what} #{inspect(id)}: surface #{inspect(at.surface)} has no anchor " <>
                "#{inspect(id)} in #{state.manifest} (it has #{inspect(anchor_ids(state, at.surface))})"

            [blocker(at, entity, :anchor, id, at.surface, message)]

          anchor ->
            uses = Map.get(anchor, "steps", @default_uses)

            if use in uses,
              do: [],
              else: [
                err(
                  at,
                  entity,
                  "#{what} #{inspect(id)}: the anchor is for #{Enum.join(uses, ", ")}, " <>
                    "not #{use} (its `steps` in #{state.manifest})"
                )
              ]
        end
    end
  end

  defp surface(at, entity, id) do
    if SurfaceLookup.known?(at.registry, id),
      do: [],
      else: [
        blocker(
          at,
          entity,
          :surface,
          id,
          nil,
          "#{inspect(id)} is not a surface in #{inspect(at.registry)}"
        )
      ]
  end

  defp blocker(at, entity, kind, id, surface, message) do
    {:blocker, %{kind: kind, id: id, surface: surface, step: at.step, message: message},
     err(at, entity, message)}
  end

  defp err(at, entity, message), do: Errors.error(at.dsl, entity, at.path, message)

  # Options and the manifest file.

  defp manifest_path(opts) do
    unknown = Keyword.keys(opts) -- [:manifest, :translate, :gettext]

    cond do
      unknown != [] ->
        {:error, "takes `manifest:`, `translate:` and `gettext:`, got #{inspect(unknown)}"}

      is_binary(opts[:manifest]) ->
        {:ok, opts[:manifest]}

      true ->
        {:error, "needs `manifest:`, the path of the app's DOM anchor manifest"}
    end
  end

  defp translate(opts) do
    case {opts[:translate], opts[:gettext]} do
      {nil, nil} ->
        {:ok, nil}

      {{module, fun}, nil} when is_atom(module) and is_atom(fun) ->
        {:ok, {:translate, {module, fun}}}

      {nil, {backend, domain}} when is_atom(backend) and is_binary(domain) ->
        {:ok, {:gettext, {backend, domain}}}

      {nil, other} ->
        {:error, "`gettext:` is `{backend, \"domain\"}`, got #{inspect(other)}"}

      {other, nil} ->
        {:error, "`translate:` is `{module, function}`, got #{inspect(other)}"}

      _both ->
        {:error, "give `translate:` or `gettext:`, not both"}
    end
  end

  defp read(path) do
    case File.read(path) do
      {:ok, bytes} -> {:ok, bytes}
      {:error, reason} -> {:error, "cannot read manifest #{path}: #{:file.format_error(reason)}"}
    end
  end

  defp decode(bytes, path) do
    case Jason.decode(bytes) do
      {:ok, %{} = data} -> {:ok, data}
      {:ok, _other} -> {:error, "manifest #{path} is not a JSON object"}
      {:error, error} -> {:error, "manifest #{path} is not JSON: #{Exception.message(error)}"}
    end
  end

  # The manifest as `{global, %{surface => anchors}}`, anchors by id; every problem
  # is reported at once.
  defp manifest(data, path) do
    top = Map.keys(data) -- ~w(format source anchors surfaces)

    {global, global_problems} = anchors(Map.get(data, "anchors"), "anchors")

    {surfaces, surface_problems} =
      case Map.get(data, "surfaces", %{}) do
        %{} = surfaces ->
          Enum.reduce(Enum.sort(surfaces), {%{}, []}, fn {id, surface}, {acc, problems} ->
            case surface do
              %{"anchors" => list} = s when map_size(s) == 1 ->
                {anchors, more} = anchors(list, "surfaces.#{id}.anchors")
                clashes = for key <- Map.keys(anchors), Map.has_key?(global, key), do: key

                clash_problems =
                  for key <- clashes,
                      do: "surfaces.#{id}.anchors: #{inspect(key)} is also a global anchor"

                {Map.put(acc, id, anchors), problems ++ more ++ clash_problems}

              _other ->
                {acc, problems ++ ["surfaces.#{id}: is an object with only `anchors`"]}
            end
          end)

        _other ->
          {%{}, ["surfaces: is an object of surface id to its anchors"]}
      end

    problems =
      if(data["format"] == 1, do: [], else: ["format: is 1, got #{inspect(data["format"])}"]) ++
        Enum.map(top, &"#{&1}: is not a key of the manifest") ++
        if(is_map(Map.get(data, "source", %{})), do: [], else: ["source: is an object"]) ++
        global_problems ++ surface_problems

    case problems do
      [] -> {:ok, global, surfaces}
      problems -> {:error, "manifest #{path}: " <> Enum.join(problems, "; ")}
    end
  end

  defp anchors(nil, "anchors"), do: {%{}, ["anchors: is required (a list, possibly empty)"]}

  defp anchors(list, where) when is_list(list) do
    list
    |> Enum.with_index()
    |> Enum.reduce({%{}, []}, fn {anchor, index}, {acc, problems} ->
      at = "#{where}[#{index}]"

      case anchor_problems(anchor, at) do
        [] ->
          id = anchor["id"]

          if Map.has_key?(acc, id),
            do: {acc, problems ++ ["#{at}: anchor #{inspect(id)} is declared more than once"]},
            else: {Map.put(acc, id, anchor), problems}

        more ->
          {acc, problems ++ more}
      end
    end)
  end

  defp anchors(_other, where), do: {%{}, ["#{where}: is a list of anchors"]}

  defp anchor_problems(%{} = anchor, at) do
    unknown = Map.keys(anchor) -- @anchor_keys
    id = anchor["id"]

    Enum.concat([
      Enum.map(unknown, &"#{at}.#{&1}: is not a key of an anchor"),
      if(is_binary(id) and Regex.match?(@id, id),
        do: [],
        else: ["#{at}.id: is a string of letters, digits, `_`, `.`, `:` and `-`"]
      ),
      address_problems(anchor, at),
      strings(anchor, ~w(testid role name_key key_attribute description), at),
      names_problems(anchor["names"], at),
      steps_problems(anchor["steps"], at),
      if(
        is_nil(anchor["sources"]) or
          (is_list(anchor["sources"]) and Enum.all?(anchor["sources"], &is_binary/1)),
        do: [],
        else: ["#{at}.sources: is a list of strings"]
      )
    ])
  end

  defp anchor_problems(_other, at), do: ["#{at}: is an object"]

  defp address_problems(anchor, at) do
    case {Map.has_key?(anchor, "testid"), Map.has_key?(anchor, "role")} do
      {true, false} ->
        if Map.has_key?(anchor, "name_key") or Map.has_key?(anchor, "names"),
          do: ["#{at}: a test id anchor has no `name_key` or `names`"],
          else: []

      {false, true} ->
        []

      _neither_or_both ->
        ["#{at}: has exactly one of `testid` and `role`"]
    end
  end

  defp strings(anchor, keys, at) do
    for key <- keys,
        Map.has_key?(anchor, key),
        not (is_binary(anchor[key]) and (anchor[key] != "" or key == "description")),
        do: "#{at}.#{key}: is a non-empty string"
  end

  defp names_problems(nil, _at), do: []

  defp names_problems(%{} = names, at) do
    for {locale, name} <- names,
        not (is_binary(name) and name != ""),
        do: "#{at}.names.#{locale}: is a non-empty string"
  end

  defp names_problems(_other, at), do: ["#{at}.names: is an object of locale to name"]

  defp steps_problems(nil, _at), do: []

  defp steps_problems(steps, at) when is_list(steps) do
    bad = Enum.reject(steps, &(&1 in @uses))

    cond do
      bad != [] -> ["#{at}.steps: #{inspect(bad)} are not among #{inspect(@uses)}"]
      Enum.uniq(steps) != steps -> ["#{at}.steps: names a step more than once"]
      true -> []
    end
  end

  defp steps_problems(_other, at), do: ["#{at}.steps: is a list of step kinds"]
end

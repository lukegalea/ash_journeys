defmodule AshJourneys.Tour do
  @moduledoc """
  A proven journey's tour of one surface, as plain data: the steps its main
  persona takes there, each with the element it acts on, for a host to play on
  the page the reader has open.

  A tour is one more projection of the journey, so it follows `AshJourneys.Index`'s
  rule: it exists only in a locale an approved run still proves the journey in
  (`AshJourneys.Index.guide/5`), and every text in it is what that run recorded
  (`AshJourneys.Manifest`'s `texts`). A journey that is not proven gives no tour,
  only the refusal and its reasons.

  ## Which steps

  The main persona is the first one the journey declares. The tour of a surface is
  every step that persona takes while on it (the IR's step `surface`), in
  declaration order. Steps of other personas, and the main persona's steps on
  other surfaces, are not in it. `continues` is the main persona's next step after
  the last one on this surface, with the surface it is on, or `nil` when the main
  persona's part ends here (the journey's `outcome` is then what is left to say).

  ## Anchors

  A step's target is what it acts on first: its first row action, fill, wizard
  Next or Back, submit, row opened or search. Its anchor is the element the
  journey runner acts on for it, as the surface's A2UI manifest names it
  (`AshA2ui.Manifest`, built with the `:manifest_opts` the runs use), following
  what the persona did before on the same page as the runner does:

    * a row action: the action's control in a row;
    * a row opened: the table's primary action in a row, or the row itself where
      the catalog draws none (`selector` is then `nil`);
    * a search: the table's search box;
    * a fill or submit of a form that is not open yet: the control that opens it
      (in a row, for an edit form);
    * a fill of an open form: the first field it fills, in the form's field order;
    * a submit of an open form: its submit control;
    * Next and Back: the control of the step the form is on.

  An anchor is `%{selector:, shadow:, row:}`. `selector` is the manifest's CSS
  selector, and `shadow` says whether an element it names sits inside a shadow
  root (the manifest's `locators`). With `row: nil` the selector names one element
  on the page. With `row` set, the step acts on a row: the anchor is the element
  `selector` names inside the first row the reader can see that has it (`row.selector`
  frames a row; with `visible_only`, only a visible frame counts). The world's
  named row (the leaver, the new team) is not the reader's; any of the reader's
  rows shows where the control is. When the reader has no such row, nothing on
  the page is the step's element, and the player says so instead of highlighting.

  A step that presses a pinned act is anchored on the act's button, which the
  page pins and so is on the page, not in a row.

  A step that acts through one of the manifest's `anchors` (`primary_action`,
  `reveal`, `select_card`, `tab`, `sort`, `page`) is anchored on that anchor's
  `selector`, inside a row of its table when the anchor acts on a row. The
  manifest draws these into the light DOM, so `shadow` is `false`; a host-drawn
  anchor (a tab or a card) is the host's to draw, and the tour names it all the
  same.

  A step that acts on nothing on the page (it opens the surface, looks, expects,
  or goes back in the browser's history) has `anchor: nil`: its text is shown
  without an element.

  ## Before a run proves it

  `for_declaration/4` is the tour the declaration gives now, with the texts the
  journey resolves to now and no proof. It is for the run that checks tours
  (`ash_browser_tests`): the run that approves a new or changed journey must check
  the tours it will prove, and the lock cannot give them yet. A reader is shown
  `for_surface/6`'s tour only.

  A step whose target has no anchor refuses the whole tour (`:unanchored`): the
  surface no longer has the target, the manifest names no selector for it, or the
  selector uses an attribute none of the surface's locators names. A step is
  never dropped. A surface the main persona takes no step on has no tour
  (`:no_steps`).

  Nothing here plays a tour or names a player's types.
  """

  alias AshJourneys.{Index, Info, L10n, Lock, SurfaceLookup}

  # The body node types that act on the surface the persona is on (`AshJourneys.Index`).
  @acts ~w(row_action press fill next_step back submit open_row search) ++
          ~w(primary_action reveal select_card tab sort page)

  @typedoc """
  Why a journey has no tour of a surface: `AshJourneys.Lock.verify/6`'s refusals,
  and the tour's own. `:untranslated` is `for_declaration/4`'s only: the journey's
  text does not resolve in the locale.
  """
  @type refusal :: Lock.refusal() | :no_steps | :unanchored | :untranslated

  @typedoc "The element a step acts on (see the moduledoc)."
  @type anchor :: %{
          selector: String.t() | nil,
          shadow: boolean(),
          row: %{selector: String.t(), visible_only: boolean()} | nil
        }

  @typedoc """
  One step of a tour: its name, its `title` (the text of its first `say`, as the
  approved run recorded it), its `body` (the rest of its narration, in
  `AshJourneys.Index`'s `t:AshJourneys.Index.step/0` shape) and its `anchor`.
  """
  @type step :: %{
          name: String.t(),
          title: String.t(),
          body: [map()],
          anchor: anchor() | nil
        }

  @typedoc """
  A journey's tour of one surface in one locale. `title` and `outcome` are the
  journey's, as the approved run recorded them; `proof` is the approved run
  (`t:AshJourneys.Index.proof/0`), or `nil` for `for_declaration/4`'s tour;
  `persona` is the main persona.
  """
  @type t :: %{
          journey: String.t(),
          surface: String.t(),
          locale: String.t(),
          persona: String.t(),
          proof: Index.proof() | nil,
          title: String.t(),
          outcome: String.t() | nil,
          steps: [step()],
          continues: %{step: String.t(), surface: String.t() | nil, title: String.t()} | nil
        }

  @doc """
  `journey`'s tour of `surface` (an id, as an atom or a string) in `locale`, under
  the project root `root`, or the refusal with its reasons. Options are
  `AshJourneys.Index.status/5`'s: `:manifest_opts`, the `AshA2ui.Manifest`
  options the surfaces render with, which the anchors are read with too.
  """
  @spec for_surface(
          Path.t(),
          Lock.t(),
          Index.journey(),
          atom() | String.t(),
          String.t(),
          keyword()
        ) ::
          {:ok, t()} | {:error, refusal(), [String.t()]}
  def for_surface(root, lock, journey, surface, locale, opts \\ []) do
    case Index.guide(root, lock, journey, locale, opts) do
      %{status: :proven} = guide ->
        tour(guide, journey, to_string(surface), Keyword.get(opts, :manifest_opts, []))

      %{status: refusal, reasons: reasons} ->
        {:error, refusal, reasons}
    end
  end

  @doc """
  `journey`'s tour of `surface` in `locale` as its declaration gives it now,
  whether or not an approved run proves it (see "Before a run proves it"). The
  steps and anchors are `for_surface/6`'s; the texts are what the journey's text
  resolves to now in `locale` (`AshJourneys.L10n.texts/3`), and `proof` is `nil`.
  Options: `:manifest_opts`, as `for_surface/6`'s. Refused as `:no_steps` and
  `:unanchored` as `for_surface/6` is, and `:untranslated` when the texts do not
  resolve.
  """
  @spec for_declaration(Index.journey(), atom() | String.t(), String.t(), keyword()) ::
          {:ok, t()} | {:error, :no_steps | :unanchored | :untranslated, [String.t()]}
  def for_declaration(%{ir: ir} = journey, surface, locale, opts \\ []) do
    manifest_opts = Keyword.get(opts, :manifest_opts, [])

    case L10n.texts(journey, locale, manifest_opts) do
      {:ok, texts} ->
        guide = %{
          id: ir["id"],
          locale: locale,
          proof: nil,
          title: texts["title"],
          outcome: texts["outcome"],
          steps:
            Enum.map(ir["steps"], &%{name: &1["name"], narration: Index.narration(&1, texts)})
        }

        tour(guide, journey, to_string(surface), manifest_opts)

      {:error, problems} ->
        {:error, :untranslated, problems}
    end
  end

  defp tour(guide, %{module: module, ir: ir}, surface, manifest_opts) do
    persona = main_persona(ir)
    # A tour is drawn over the default app's surfaces: steps on another app are not
    # on them.
    mains = Enum.filter(ir["steps"], &(&1["as"] == persona and not Map.has_key?(&1, "app")))
    texts = Map.new(guide.steps, &{&1.name, &1.narration})

    case Enum.filter(mains, &(&1["surface"] == surface)) do
      [] ->
        {:error, :no_steps,
         ["the main persona (#{persona}) takes no step on surface #{inspect(surface)}"]}

      steps ->
        targets = targets(mains)
        registry = Info.surface_registry(module)

        {anchors, problems} =
          Enum.map_reduce(steps, [], fn step, problems ->
            case anchor_of(targets[step["name"]], surface, registry, manifest_opts) do
              {:ok, anchor} ->
                {anchor, problems}

              {:error, problem} ->
                {nil,
                 problems ++ ["step #{step["name"]} on surface #{inspect(surface)}: #{problem}"]}
            end
          end)

        if problems == [] do
          {:ok,
           %{
             journey: guide.id,
             surface: surface,
             locale: guide.locale,
             persona: persona,
             proof: guide.proof,
             title: guide.title,
             outcome: guide.outcome,
             steps:
               Enum.zip_with(steps, anchors, fn step, anchor ->
                 {title, body} = title_and_body(texts[step["name"]])
                 %{name: step["name"], title: title, body: body, anchor: anchor}
               end),
             continues: continues(mains, List.last(steps), texts)
           }}
        else
          {:error, :unanchored, problems}
        end
    end
  end

  defp main_persona(%{"personas" => [%{"name" => name} | _others]}), do: name
  defp main_persona(_ir), do: nil

  # A step's title is its first `say`; its body is the rest of its narration, in order.
  defp title_and_body(narration) do
    {before, [say | rest]} = Enum.split_while(narration, &(&1.type != :say))
    {say.text, before ++ rest}
  end

  defp continues(mains, last, texts) do
    case Enum.drop_while(mains, &(&1 != last)) do
      [_last, next | _rest] ->
        {title, _body} = title_and_body(texts[next["name"]])
        %{step: next["name"], surface: next["surface"], title: title}

      _ending ->
        nil
    end
  end

  # --- Targets ---------------------------------------------------------------------

  # Each step's first acting node, with the forms the persona had open on the page
  # before it (form id => the index of the wizard step it is on). `open` starts a
  # fresh page, as the runner's does.
  defp targets(steps) do
    {pairs, _walked} =
      Enum.map_reduce(steps, %{}, fn step, forms ->
        {first, forms} =
          Enum.reduce(step["body"], {nil, forms}, fn node, {first, forms} ->
            first = if first == nil and node["type"] in @acts, do: {node, forms}, else: first
            {first, walk(node, forms)}
          end)

        {{step["name"], first}, forms}
      end)

    Map.new(pairs)
  end

  defp walk(%{"type" => "open"}, _forms), do: %{}
  defp walk(%{"type" => "fill", "form" => form}, forms), do: Map.put_new(forms, form, 0)
  defp walk(%{"type" => "submit", "form" => form}, forms), do: Map.delete(forms, form)

  # Browser history leaves the page, as `open` does.
  defp walk(%{"type" => "back", "anchor" => _anchor}, _forms), do: %{}
  defp walk(%{"type" => "next_step", "form" => form}, forms), do: step_by(forms, form, 1)
  defp walk(%{"type" => "back", "form" => form}, forms), do: step_by(forms, form, -1)
  defp walk(_node, forms), do: forms

  defp step_by(forms, form, by) do
    if Map.has_key?(forms, form), do: Map.update!(forms, form, &(&1 + by)), else: forms
  end

  # --- Anchors ---------------------------------------------------------------------

  defp anchor_of(nil, _surface, _registry, _opts), do: {:ok, nil}

  # A step that acts through a manifest anchor: the anchor's own selector, in a row
  # of its table when it acts on one. Browser history has no element on the page.
  defp anchor_of({%{"anchor" => id, "type" => type} = node, _forms}, surface, registry, opts) do
    kind = Map.fetch!(AshJourneys.Dsl.anchored_kinds(), String.to_existing_atom(type))
    # A history anchor is on the surface the browser goes back to.
    surface = if type == "back", do: node["to"], else: surface

    with {:ok, surface} <- surface_id(surface),
         {:ok, manifest} <- SurfaceLookup.manifest(registry, surface, opts),
         {:ok, anchor} <- SurfaceLookup.anchor(manifest, id, kind, surface) do
      anchored(anchor, manifest, surface)
    end
  end

  defp anchor_of({node, forms}, surface, registry, opts) do
    with {:ok, id} <- surface_id(surface),
         {:ok, manifest} <- SurfaceLookup.manifest(registry, id, opts),
         {:ok, selector, row} <- target(node, forms, manifest, id) do
      anchor(manifest, selector, row)
    end
  end

  defp target(%{"type" => "row_action", "id" => id}, _walked, manifest, surface) do
    with {:ok, action} <- SurfaceLookup.row_action(manifest, id, surface),
         {:ok, row} <- row_frame(manifest, action.table, surface),
         do: {:ok, action.selector, row}
  end

  defp target(%{"type" => "press", "act" => name}, _walked, manifest, surface) do
    with {:ok, name} <- act_name(name),
         {:ok, act} <- SurfaceLookup.pinned_act(manifest, name, surface),
         do: {:ok, act.selector, nil}
  end

  defp target(%{"type" => "open_row", "table" => id}, _walked, manifest, surface) do
    with {:ok, table} <- SurfaceLookup.table(manifest, id, surface),
         {:ok, row} <- row_frame(manifest, id, surface) do
      case table.primary_action do
        %{selector: selector} -> {:ok, selector, row}
        nil -> {:ok, nil, row}
      end
    end
  end

  defp target(%{"type" => "search", "table" => id}, _walked, manifest, surface) do
    case SurfaceLookup.table(manifest, id, surface) do
      {:ok, %{search: %{selector: selector}}} -> {:ok, selector, nil}
      {:ok, _table} -> {:error, "table #{inspect(id)} draws no search box"}
      error -> error
    end
  end

  defp target(%{"type" => type, "form" => id} = node, forms, manifest, surface) do
    with {:ok, form} <- SurfaceLookup.form(manifest, id, surface) do
      case Map.fetch(forms, id) do
        :error when type in ~w(fill submit) -> opener(form, manifest, surface)
        :error -> {:error, "form #{inspect(id)} is not open (#{type})"}
        {:ok, at} -> control(node, form, at)
      end
    end
  end

  # The control that opens a form: the create button, or an edit form's control
  # in a row of its table.
  defp opener(%{open_selector: nil, id: id}, _manifest, _surface),
    do: {:error, "form #{inspect(id)} has no control that opens it"}

  defp opener(%{mode: :update} = form, manifest, surface) do
    with {:ok, row} <- row_frame(manifest, form.table, surface),
         do: {:ok, form.open_selector, row}
  end

  defp opener(form, _manifest, _surface), do: {:ok, form.open_selector, nil}

  defp control(%{"type" => "fill", "values" => values}, form, _at) do
    case Enum.find(form.fields, &Map.has_key?(values, Atom.to_string(&1.name))) do
      nil ->
        {:error, "form #{inspect(form.id)} has none of the fields #{inspect(Map.keys(values))}"}

      field ->
        {:ok, field.selector, nil}
    end
  end

  defp control(%{"type" => "submit"}, form, _at), do: {:ok, form.submit_selector, nil}

  defp control(%{"type" => type}, form, at) do
    {key, what} =
      if type == "next_step", do: {:next_selector, "Next"}, else: {:back_selector, "Back"}

    case if(at >= 0, do: Enum.at(form.steps, at)) do
      nil ->
        {:error, "form #{inspect(form.id)} is on no wizard step for #{what}"}

      step ->
        case Map.fetch!(step, key) do
          nil -> {:error, "step #{inspect(step.id)} of form #{inspect(form.id)} has no #{what}"}
          selector -> {:ok, selector, nil}
        end
    end
  end

  # An act name in an IR names a declared act, so its atom exists.
  defp act_name(name) do
    {:ok, String.to_existing_atom(name)}
  rescue
    ArgumentError -> {:error, "#{inspect(name)} is not an act"}
  end

  defp anchored(%{selector: nil}, _manifest, _surface), do: {:ok, nil}

  defp anchored(%{selector: selector, row: true, table: table}, manifest, surface) do
    with {:ok, row} <- row_frame(manifest, table, surface),
         do: {:ok, %{selector: selector, shadow: false, row: row}}
  end

  defp anchored(%{selector: selector}, _manifest, _surface),
    do: {:ok, %{selector: selector, shadow: false, row: nil}}

  defp row_frame(manifest, id, surface) do
    case SurfaceLookup.table(manifest, id, surface) do
      {:ok, %{row_frame: %{selector: _, visible_only: _} = frame}} ->
        {:ok, Map.take(frame, [:selector, :visible_only])}

      {:ok, _table} ->
        {:error, "table #{inspect(id)} frames no row"}

      error ->
        error
    end
  end

  @doc false
  # The anchor of `selector` (`nil`: the row itself) in an optional `row`, when every
  # attribute they select by is one the manifest's locators name.
  @spec anchor(map(), String.t() | nil, map() | nil) :: {:ok, anchor()} | {:error, String.t()}
  def anchor(_manifest, nil, nil), do: {:error, "the manifest names no selector for it"}

  def anchor(%{locators: locators} = manifest, selector, row) when is_map(locators) do
    by_attribute =
      locators
      |> Map.values()
      |> Map.new(&{&1.attribute, &1.shadow})
      |> Map.merge(pinned_bar(manifest))

    reads =
      for selector <- [selector, row && row.selector], selector != nil do
        case attributes(selector) do
          [] ->
            {:error, "#{selector} selects by no attribute"}

          attributes ->
            case Enum.reject(attributes, &Map.has_key?(by_attribute, &1)) do
              [] ->
                {:ok, Enum.any?(attributes, &by_attribute[&1])}

              unknown ->
                {:error,
                 "#{selector} selects by #{Enum.join(unknown, ", ")}, " <>
                   "which none of the surface's locators names"}
            end
        end
      end

    case for({:error, problem} <- reads, do: problem) do
      [] ->
        {:ok, %{selector: selector, shadow: Enum.any?(reads, &(&1 == {:ok, true})), row: row}}

      problems ->
        {:error, Enum.join(problems, "; ")}
    end
  end

  def anchor(manifest, _selector, _row),
    do:
      {:error, "the surface's manifest (version #{inspect(manifest[:version])}) has no locators"}

  # GAP: the manifest's `locators` do not name the pinned acts bar (lukegalea/ash_a2ui#423);
  # its own selector says which attribute marks it, in the light DOM.
  defp pinned_bar(%{pinned_acts: %{selector: selector}}),
    do: Map.new(attributes(selector), &{&1, false})

  defp pinned_bar(_manifest), do: %{}

  defp attributes(selector),
    do: for([_, attribute] <- Regex.scan(~r/\[\s*([\w-]+)/, selector), do: attribute)

  # A surface id names a registered surface, so its atom exists.
  defp surface_id(surface) do
    {:ok, String.to_existing_atom(surface)}
  rescue
    ArgumentError -> {:error, "#{inspect(surface)} is not a surface"}
  end
end

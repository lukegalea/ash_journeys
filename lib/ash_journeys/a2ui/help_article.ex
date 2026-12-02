if Code.ensure_loaded?(AshA2ui.Manifest) do
  defmodule AshJourneys.A2ui.HelpArticle do
    @moduledoc """
    A proven journey in one locale as the admin catalog's `helpArticle` component
    (ash_a2ui's admin catalog, 3.21): its steps numbered, each with its words, its
    figures and its notes, then the outcome and the line that says which run proves
    it. The node is plain data (string keys, JSON-ready); nothing here names an
    ash_a2ui function, so a host on an older ash_a2ui compiles, and a node its
    catalog does not define is refused by the catalog, not by this module.

    It is one more projection of the journey, so it follows `AshJourneys.Index`'s
    rule: a node exists only in a locale an approved run still proves the journey
    in (`AshJourneys.Index.guide/5`), and every word in it is what that run
    recorded. A journey that is not proven gives no node, only the refusal and its
    reasons.

    ## The words

    A step's paragraphs are its `say`s, in order. The `ui/1` labels in a `say` are
    runs with `strong: true`: the text is translated again with each label held as
    a marker, then split on the markers, and the labels filled back in from the
    approved run. The runs of a paragraph must read exactly as the approved run
    recorded it, or the node is refused (`:drifted`). A step's notes are its
    `note`s, each with the word for its kind in the reader's language
    (`AshJourneys.Manual.strings/0`'s `:info`, `:tip` and `:warning`, translated by
    the journey's Gettext backend). A figure's alt text is its step's first `say`,
    without emphasis, and its size is the approved file's. A figure has no caption.

    ## Figures and "Show me"

    The host says where a figure is served (`:figure_url`, called with the
    approved file's digest, the name `mix ash_journeys.export` publishes it under).

    `showMe` is set only when the guide has a proven tour of the surface the host
    names (`:tour_surface`, `AshJourneys.Tour.for_surface/6`). Its label and action
    are the host's (`:show_me`): the label is a words the reader reads, so it is
    already in `locale`. A tour that is refused (not proven, no step there, a step
    without an anchor) leaves `showMe` out and the article stands without it.
    """

    alias AshJourneys.{Index, Info, L10n, Lock, Manual, Tour}

    @marker_start "\u{E000}"
    @marker_end "\u{E001}"
    @marker ~r/\x{E000}(\w+)\x{E001}/u

    @typedoc "Why a journey has no node: `AshJourneys.Lock.verify/6`'s refusals, and this module's own."
    @type refusal :: Lock.refusal() | :untranslated | :figure_url

    @doc """
    `journey`'s `helpArticle` node in `locale`, under the project root `root`, or
    the refusal with its reasons. Options:

      * `:figure_url` (required): a function from a figure's digest to the address
        it is served at; a blank address refuses the node (`:figure_url`);
      * `:tour_surface` and `:show_me`: a surface id and the `showMe` map
        (`%{label: String.t(), action: %{name: String.t(), context: map()}}`), both
        or neither; the node has `showMe` when `journey` has a proven tour of that
        surface;
      * `:manifest_opts`: `AshJourneys.Index.status/5`'s.
    """
    @spec node(Path.t(), Lock.t(), Index.journey(), String.t(), keyword()) ::
            {:ok, map()} | {:error, refusal(), [String.t()]}
    def node(root, lock, %{module: module, ir: ir} = journey, locale, opts) do
      figure_url = Keyword.fetch!(opts, :figure_url)
      show_me = show_me_option(opts)

      case Index.guide(root, lock, journey, locale, opts) do
        %{status: :proven} = guide ->
          with {:ok, words} <- words(module, locale),
               {:ok, proof} <- proof(module, locale, guide.proof),
               {:ok, steps} <- steps(module, ir, guide, locale, words, figure_url) do
            {:ok,
             %{"id" => "root", "component" => "helpArticle", "title" => guide.title}
             |> put("goal", guide.goal)
             |> Map.put("steps", steps)
             |> put("outcome", guide.outcome)
             |> Map.put("proof", proof)
             |> put("showMe", show_me(show_me, root, lock, journey, locale, opts))}
          end

        %{status: refusal, reasons: reasons} ->
          {:error, refusal, reasons}
      end
    end

    defp show_me_option(opts) do
      case {opts[:tour_surface], opts[:show_me]} do
        {nil, nil} ->
          nil

        {surface, %{label: label, action: %{name: name} = action}}
        when surface != nil and is_binary(label) and is_binary(name) ->
          {surface, %{"label" => label, "action" => stringify(action)}}

        _inconsistent ->
          raise ArgumentError,
                ":tour_surface and :show_me go together, and :show_me is " <>
                  "%{label: label, action: %{name: name, context: context}}"
      end
    end

    defp show_me(nil, _root, _lock, _journey, _locale, _opts), do: nil

    defp show_me({surface, node}, root, lock, journey, locale, opts) do
      case Tour.for_surface(root, lock, journey, surface, locale, opts) do
        {:ok, _tour} -> node
        {:error, _refusal, _reasons} -> nil
      end
    end

    defp stringify(map) when is_map(map),
      do: Map.new(map, fn {key, value} -> {to_string(key), stringify(value)} end)

    defp stringify(value), do: value

    defp put(map, _key, nil), do: map
    defp put(map, key, value), do: Map.put(map, key, value)

    # The words of the node that no journey says: the note kinds and the proof line.
    defp words(module, locale) do
      backend = Info.gettext(module)
      gettext_locale = Info.gettext_locale(module, locale)
      strings = Manual.strings()

      kinds =
        for kind <- [:info, :tip, :warning],
            do: {kind, L10n.text(backend, strings[kind], %{}, gettext_locale)}

      case for({_kind, {:error, problems}} <- kinds, problem <- problems, do: problem) do
        [] -> {:ok, Map.new(kinds, fn {kind, {:ok, text}} -> {kind, text} end)}
        problems -> {:error, :untranslated, problems}
      end
    end

    defp proof(module, locale, %{run_id: run, commit: commit}) do
      backend = Info.gettext(module)
      gettext_locale = Info.gettext_locale(module, locale)
      bindings = %{run: run, commit: binary_part(commit, 0, min(12, byte_size(commit)))}

      case L10n.text(backend, Manual.strings().proof, bindings, gettext_locale) do
        {:ok, line} -> {:ok, line}
        {:error, problems} -> {:error, :untranslated, problems}
      end
    end

    defp steps(module, ir, guide, locale, words, figure_url) do
      backend = Info.gettext(module)
      gettext_locale = Info.gettext_locale(module, locale)
      irs = Map.new(ir["steps"], &{&1["name"], &1})

      results =
        guide.steps
        |> Enum.with_index(1)
        |> Enum.map(fn {step, number} ->
          step(step, irs[step.name], number, backend, gettext_locale, words, figure_url)
        end)

      case for({:error, _refusal, reasons} <- results, reason <- reasons, do: reason) do
        [] ->
          {:ok, for({:ok, step} <- results, do: step)}

        reasons ->
          {:error, first_refusal(results), Enum.map(reasons, &"#{guide.id} (#{locale}): #{&1}")}
      end
    end

    defp first_refusal(results),
      do:
        Enum.find_value(results, fn
          {:error, refusal, _} -> refusal
          _ -> nil
        end)

    defp step(step, ir_step, number, backend, gettext_locale, words, figure_url) do
      says = Enum.filter(step.narration, &(&1.type == :say))
      irs = Enum.filter(ir_step["narration"], &(&1["type"] == "say"))

      with {:ok, paragraphs} <-
             paragraphs(step.name, Enum.zip(says, irs), backend, gettext_locale),
           {:ok, figures} <- figures(step, say_text(says), figure_url) do
        notes =
          for %{type: :note, kind: kind, text: text} <- step.narration,
              do: %{"kind" => Atom.to_string(kind), "label" => words[kind], "text" => text}

        {:ok,
         %{"number" => number, "text" => paragraphs}
         |> put("figures", if(figures == [], do: nil, else: figures))
         |> put("notes", if(notes == [], do: nil, else: notes))}
      end
    end

    defp say_text([%{text: text} | _]), do: text

    defp paragraphs(name, pairs, backend, gettext_locale) do
      results =
        Enum.map(pairs, fn {say, ir} -> paragraph(name, say, ir, backend, gettext_locale) end)

      case for({:error, _, reasons} <- results, reason <- reasons, do: reason) do
        [] -> {:ok, for({:ok, runs} <- results, do: runs)}
        reasons -> {:error, elem(Enum.find(results, &match?({:error, _, _}, &1)), 1), reasons}
      end
    end

    # The say's msgid translated with each label held as a marker, then split on the
    # markers; the labels are the approved run's.
    defp paragraph(
           name,
           %{text: recorded, labels: labels},
           %{"text" => msgid, "bindings" => bindings},
           backend,
           gettext_locale
         ) do
      held =
        Map.new(bindings, fn {key, _ref} ->
          {String.to_existing_atom(key), @marker_start <> key <> @marker_end}
        end)

      with {:ok, text} <- L10n.text(backend, msgid, held, gettext_locale) do
        runs =
          @marker
          |> Regex.split(text, include_captures: true, trim: true)
          |> Enum.flat_map(fn part ->
            case Regex.run(@marker, part) do
              [^part, key] -> [%{"text" => Map.fetch!(labels, key), "strong" => true}]
              nil -> [%{"text" => part}]
            end
          end)
          |> Enum.reject(&(&1["text"] == ""))

        if Enum.map_join(runs, & &1["text"]) == recorded,
          do: {:ok, runs},
          else:
            {:error, :drifted,
             ["step #{name}: its words no longer read as the approved run recorded them"]}
      else
        {:error, problems} -> {:error, :drifted, Enum.map(problems, &"step #{name}: #{&1}")}
      end
    end

    defp figures(%{figures: figures, name: name}, alt, figure_url) do
      results =
        for figure <- figures do
          case figure_url.(figure.digest) do
            src when is_binary(src) and src != "" ->
              {:ok,
               %{"src" => src, "alt" => alt, "width" => figure.width, "height" => figure.height}}

            other ->
              {:error, :figure_url,
               ["step #{name}: figure #{figure.name} has no address (#{inspect(other)})"]}
          end
        end

      case for({:error, _, reasons} <- results, reason <- reasons, do: reason) do
        [] -> {:ok, for({:ok, figure} <- results, do: figure)}
        reasons -> {:error, :figure_url, reasons}
      end
    end
  end
end

if Code.ensure_loaded?(AshPaper.Raster) do
  # Compiled only with an ash_paper that has figures (AshPaper.Raster), the newest kernel the
  # adapter uses: under an older one, kept with `override: true`, the adapter is skipped (as are
  # its Schema and Layout) rather than failing to compile.
  defmodule AshJourneys.Manual.Paper do
    @moduledoc """
    A manual as a PDF, rendered by ash_paper. Compiled only when ash_paper is
    present: the core of ash_journeys names no ash_paper type.

    `make/5` makes one manual in one locale:

      1. its content, `AshJourneys.Manual.content/5`: the journeys as their
         approved runs recorded them, or the whole manual refused;
      2. a payload (`payload/3`) for `AshJourneys.Manual.Paper.Schema`: a section
         per journey, with its title, goal and proof line, a table of its steps
         (number, who, what to do), each `ui/1` label a strong run and the notes
         after the narration, and each step's figures: the published bytes
         (`AshJourneys.Export.published_figure/4`, as the site shows them) by
         their SHA-256, with the step's first `say` as alt text and the raster
         hash ash_paper reads back (`AshPaper.Raster.hash/1`);
      3. a render with `AshJourneys.Manual.Paper.Layout`, the host's theme and
         the figures' bytes (`figures/1`), under `limits/0`;
      4. the gate (`gate/6`): ash_paper's read-back must be `:passed`, every
         figure's pixels included, and then each step cell, heading and goal, as
         the read-back reads them (`AshPaper.Verify.blocks/3`), must equal what
         the declaration resolves to now (`AshJourneys.L10n.texts/3`, the persona
         label and the note words, translated afresh), and each step's figures
         must follow its row as the declaration lists them, computed without the
         payload.

    `generate/4` makes every manual in every locale and writes nothing; any
    refusal refuses all of them. `write!/2` writes the PDFs and
    `priv/journeys/manuals.lock.json` (`AshJourneys.Manual.Lock`), which records
    each figure's published digest. `check/4` makes them again and compares every
    PDF and every lock field with what is committed, naming each difference.

    A figure prints at the text width, as approved: never re-cropped or resized.
    `max_figure_pixels` in `limits/0` bounds the pixels ash_paper decodes for each
    one, at render and at read-back; a larger figure refuses the manual, naming it.

    The theme is the host's: `config :ash_journeys, manual_theme: {module,
    function, args}`, a call that returns an `AshPaper.Theme`.
    """

    alias AshJourneys.{Info, Json, L10n, Lock, Manual}
    alias AshJourneys.Manual.Lock, as: ManualLock
    alias AshJourneys.Manual.Paper.{Layout, Schema}
    alias AshPaper.{Payload, Render, Theme, Verify}

    # max_figure_pixels: about four times the largest approved figure so far, a
    # 1280x800 viewport (1,024,000 pixels).
    @limits [max_pages: 200, timeout_ms: 120_000, max_figure_pixels: 4_000_000]

    # A say's labels are found by interpolating each one as a sentinel no text holds.
    @open "\u{E000}"
    @close "\u{E001}"

    @typedoc "One manual made in one locale: its PDF and its lock entry."
    @type made :: %{id: String.t(), locale: String.t(), bytes: binary(), entry: map()}

    @doc "The render limits a manual renders under."
    @spec limits() :: keyword()
    def limits, do: @limits

    @doc """
    The theme `config :ash_journeys, manual_theme: {module, function, args}`
    names, or why there is none.
    """
    @spec theme() :: {:ok, Theme.t()} | {:error, [String.t()]}
    def theme do
      case Application.get_env(:ash_journeys, :manual_theme) do
        {module, function, args} when is_atom(module) and is_atom(function) and is_list(args) ->
          case apply(module, function, args) do
            %Theme{} = theme ->
              {:ok, theme}

            other ->
              {:error,
               [
                 "config :ash_journeys, manual_theme: #{inspect(module)}.#{function}/#{length(args)} " <>
                   "returned #{inspect(other)}, not an AshPaper.Theme"
               ]}
          end

        nil ->
          {:error,
           [
             "name the manuals' theme: config :ash_journeys, manual_theme: {module, function, args}"
           ]}

        other ->
          {:error,
           [
             "config :ash_journeys, manual_theme: expected {module, function, args}, got #{inspect(other)}"
           ]}
      end
    end

    @doc """
    Every configured manual in every locale it is made in, under the project root
    `root`, or every reason any of them could not be made. Writes nothing.
    `opts`: `:theme` (an `AshPaper.Theme`, required) and `:manifest_opts`.
    """
    @spec generate(Path.t(), Lock.declared(), %{String.t() => Manual.t()}, keyword()) ::
            {:ok, [made()]} | {:error, [String.t()]}
    def generate(root, declared, manuals, opts) do
      results =
        for {_id, manual} <- Enum.sort(manuals),
            locale <- manual.locales,
            do: make(root, declared, manual, locale, opts)

      case Enum.flat_map(results, &problems/1) do
        [] -> {:ok, Enum.map(results, &elem(&1, 1))}
        problems -> {:error, problems}
      end
    end

    defp problems({:ok, _}), do: []
    defp problems({:error, problems}), do: problems

    @doc """
    Writes what `generate/4` made under the project root `root`: the
    `priv/journeys/manuals/` directory afresh, one PDF per manual and locale, and
    the lock.
    """
    @spec write!(Path.t(), [made()]) :: :ok
    def write!(root, made) do
      File.rm_rf!(ManualLock.dir(root))

      for %{id: id, locale: locale, bytes: bytes} <- made do
        path = ManualLock.pdf_path(root, id, locale)
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, bytes)
      end

      File.mkdir_p!(Path.dirname(ManualLock.path(root)))
      File.write!(ManualLock.path(root), ManualLock.encode(lock(made)))
    end

    @doc "The manuals' lock for what `generate/4` made."
    @spec lock([made()]) :: ManualLock.t()
    def lock(made) do
      manuals =
        Enum.reduce(made, %{}, fn %{id: id, locale: locale, entry: entry}, manuals ->
          Map.update(manuals, id, %{locale => entry}, &Map.put(&1, locale, entry))
        end)

      %{ManualLock.new() | "manuals" => manuals}
    end

    @doc """
    Makes every configured manual again and compares it with what is committed
    under the project root `root`: each PDF's bytes, each lock entry field by
    field, entries and PDFs nothing makes any more, top-level lock keys the task does not
    write, and the lock file's bytes.
    `:ok`, or every difference, each named.
    """
    @spec check(Path.t(), Lock.declared(), %{String.t() => Manual.t()}, keyword()) ::
            :ok | {:error, [String.t()]}
    def check(root, declared, manuals, opts) do
      with {:ok, made} <- generate(root, declared, manuals, opts),
           {:ok, committed} <- read_lock(root, made) do
        expected = lock(made)

        problems =
          Enum.flat_map(made, &compare(&1, committed, root)) ++
            unknown_keys(committed, expected) ++
            orphans(committed, expected) ++
            stray_files(root, made) ++
            bytes(root, committed, expected)

        if problems == [], do: :ok, else: {:error, problems}
      end
    end

    defp read_lock(root, made) do
      case ManualLock.read(root) do
        {:ok, nil} when made == [] ->
          {:ok, ManualLock.new()}

        {:ok, nil} ->
          {:error, ["priv/journeys/manuals.lock.json is missing; run mix ash_journeys.manual"]}

        {:ok, lock} ->
          {:ok, lock}

        {:error, problems} ->
          {:error, problems}
      end
    end

    defp compare(%{id: id, locale: locale, bytes: bytes, entry: entry}, committed, root) do
      name = "manual #{id} (#{locale})"

      locked =
        case committed["manuals"][id][locale] do
          nil -> [name <> " is not in the lock"]
          locked -> fields(name, locked, entry)
        end

      path = ManualLock.pdf_path(root, id, locale)

      file =
        case File.read(path) do
          {:ok, ^bytes} ->
            []

          {:ok, other} ->
            [
              "#{name}: #{Path.relative_to(path, root)} is not the PDF the manual renders to " <>
                "(its sha256 is #{AshJourneys.Json.sha256(other)}, the render's is #{entry["pdf_sha256"]})"
            ]

          {:error, _} ->
            ["#{name}: #{Path.relative_to(path, root)} is missing"]
        end

      locked ++ file
    end

    # Each field that differs, by its path in the entry.
    defp fields(name, locked, expected, path \\ []) do
      keys = Enum.sort(Enum.uniq(Map.keys(locked) ++ Map.keys(expected)))

      Enum.flat_map(keys, fn key ->
        at = path ++ [key]

        case {Map.fetch(locked, key), Map.fetch(expected, key)} do
          {{:ok, same}, {:ok, same}} ->
            []

          {{:ok, %{} = a}, {:ok, %{} = b}} ->
            fields(name, a, b, at)

          {:error, {:ok, value}} ->
            ["#{name}: #{Enum.join(at, ".")} is not in the lock (it is #{inspect(value)})"]

          {{:ok, _value}, :error} ->
            ["#{name}: the lock has #{Enum.join(at, ".")}, which the manual does not make"]

          {{:ok, a}, {:ok, b}} ->
            ["#{name}: #{Enum.join(at, ".")} is #{inspect(a)} in the lock, #{inspect(b)} now"]
        end
      end)
    end

    # The task writes the keys of `lock/1` and no others.
    defp unknown_keys(committed, expected) do
      for key <- Enum.sort(Map.keys(committed) -- Map.keys(expected)),
          do: "priv/journeys/manuals.lock.json has a key the task does not write: #{key}"
    end

    defp orphans(committed, expected) do
      for {id, locales} <- Enum.sort(committed["manuals"]),
          {locale, _entry} <- Enum.sort(locales),
          expected["manuals"][id][locale] == nil,
          do: "manual #{id} (#{locale}) is in the lock, but no configured manual makes it"
    end

    defp stray_files(root, made) do
      known = MapSet.new(made, &ManualLock.pdf_path(root, &1.id, &1.locale))

      for path <- Path.wildcard(Path.join(ManualLock.dir(root), "**/*")),
          File.regular?(path),
          not MapSet.member?(known, path),
          do: "#{Path.relative_to(path, root)} is not a manual any configured manual makes"
    end

    # A lock whose fields all match can still differ in its bytes (a hand edit to
    # its layout): it must be the bytes the task writes.
    defp bytes(root, committed, expected) do
      written = ManualLock.encode(expected)

      cond do
        committed != expected ->
          []

        File.read(ManualLock.path(root)) in [{:ok, written}, {:error, :enoent}] ->
          []

        true ->
          ["priv/journeys/manuals.lock.json is not as mix ash_journeys.manual writes it"]
      end
    end

    @doc """
    Manual `manual` in `locale`: content, payload, render and gate (see the
    moduledoc). `opts`: `:theme` (required) and `:manifest_opts`.
    """
    @spec make(Path.t(), Lock.declared(), Manual.t(), String.t(), keyword()) ::
            {:ok, made()} | {:error, [String.t()]}
    def make(root, declared, manual, locale, opts) do
      theme = Keyword.fetch!(opts, :theme)
      name = "manual #{manual.id} (#{locale})"

      with {:ok, content} <- Manual.content(root, declared, manual, locale, opts),
           {:ok, payload} <- payload(content, declared, manual),
           {:ok, rendered} <- render(payload, figures(content), theme, name),
           :ok <- gate(rendered, payload, theme, declared, manual, opts),
           {:ok, lock} <- Lock.read(root) do
        {:ok,
         %{
           id: manual.id,
           locale: locale,
           bytes: rendered.bytes,
           entry: entry(manual, content, rendered, theme, lock)
         }}
      end
    end

    defp entry(manual, content, rendered, theme, lock) do
      layout = AshPaper.Layout.of(Layout)

      %{
        "file" => ManualLock.file(manual.id, content.locale),
        "pdf_sha256" => rendered.digest,
        "document_id" => rendered.document_id,
        "pages" => rendered.page_count,
        "manual_hash" => manual.hash,
        "layout" => %{
          "key" => Atom.to_string(layout.key),
          "version" => layout.version,
          "hash" => layout.hash
        },
        "schema" => %{
          "key" => Atom.to_string(AshPaper.Schema.key(Schema)),
          "version" => AshPaper.Schema.version(Schema),
          "hash" => AshPaper.Schema.hash(Schema)
        },
        "theme" => %{"key" => theme.key, "version" => theme.version, "hash" => Theme.hash(theme)},
        "pins" => rendered.pins,
        "journeys" =>
          Map.new(content.journeys, fn journey ->
            approved = lock.journeys[journey.id][content.locale]

            {journey.id,
             %{
               "hash" => approved.hash,
               "manifest_sha256" => approved.manifest_sha256,
               "figures" =>
                 for step <- journey.steps, figure <- step.figures, into: %{} do
                   {"#{step.name}.#{figure.name}", Json.sha256(figure.bytes)}
                 end
             }}
          end)
      }
    end

    @doc """
    The bytes a manual's content (`AshJourneys.Manual.content/5`) prints as its
    figures, by their SHA-256: the published bytes, as the payload names them.
    """
    @spec figures(Manual.content()) :: %{String.t() => binary()}
    def figures(content) do
      for journey <- content.journeys,
          step <- journey.steps,
          figure <- step.figures,
          into: %{},
          do: {Json.sha256(figure.bytes), figure.bytes}
    end

    @doc """
    Renders `payload` with the manual's layout, `theme` and the `figures` it names
    (`figures/1`), under `limits/0`.
    """
    @spec render(Payload.t(), %{String.t() => binary()}, Theme.t(), String.t()) ::
            {:ok, Render.Rendered.t()} | {:error, [String.t()]}
    def render(payload, figures, theme, name) do
      case Render.render(Layout, theme, payload, [], [figures: figures] ++ @limits) do
        {:ok, rendered} -> {:ok, rendered}
        {:error, reason} -> {:error, ["#{name} did not render: #{inspect(reason)}"]}
      end
    end

    @doc """
    The payload for a manual's content (`AshJourneys.Manual.content/5`), built
    against `AshJourneys.Manual.Paper.Schema`. Each `say` becomes runs, its
    `ui/1` labels strong: its template is translated with each label as a
    sentinel, and the runs must join to exactly the text the run recorded.
    """
    @spec payload(Manual.content(), Lock.declared(), Manual.t()) ::
            {:ok, Payload.t()} | {:error, [String.t()]}
    def payload(content, declared, manual) do
      name = "manual #{manual.id} (#{content.locale})"
      sources = Enum.map(content.journeys, &journey_source(&1, content, declared))

      with [] <- Enum.flat_map(sources, &problems/1),
           source = %{journeys: Enum.map(sources, &elem(&1, 1))},
           {:ok, payload} <-
             Payload.build(Schema, source,
               title: content.title,
               locale: String.to_existing_atom(content.locale)
             ) do
        {:ok, label_columns(payload, content.strings)}
      else
        {:error, problems} -> {:error, Enum.map(problems, &"#{name}: #{inspect(&1)}")}
        problems -> {:error, problems}
      end
    end

    # The step table's headers are the manual's strings in the content's locale.
    defp label_columns(payload, strings) do
      labels = %{
        "steps.step" => strings.step,
        "steps.who" => strings.who,
        "steps.what_to_do" => strings.what_to_do
      }

      %{
        payload
        | sections:
            Enum.map(
              payload.sections,
              &Map.update!(&1, "labels", fn l -> Map.merge(l, labels) end)
            )
      }
    end

    defp journey_source(journey, content, declared) do
      %{module: module, ir: ir} = declared[journey.id]
      translate = translator(module, content.locale)

      steps =
        for {{step, ir_step}, n} <- Enum.with_index(Enum.zip(journey.steps, ir["steps"]), 1) do
          says =
            for {%{type: :say} = item, %{"text" => msgid}} <-
                  Enum.zip(step.narration, ir_step["narration"]),
                do: say_runs(item, msgid, translate)

          notes =
            for %{type: :note, kind: kind, text: text} <- step.narration,
                do: {Map.fetch!(content.strings, kind), text}

          figures = Enum.map(step.figures, &figure(&1, n, step))

          case Enum.flat_map(says ++ figures, &problems/1) do
            [] ->
              {:ok,
               {%{
                  step: Integer.to_string(n),
                  who: step.persona,
                  what_to_do: what_to_do(Enum.map(says, &elem(&1, 1)), notes)
                }, Enum.map(figures, &elem(&1, 1))}}

            problems ->
              {:error,
               Enum.map(
                 problems,
                 &"#{journey.id}, step #{step.name} (#{content.locale}): #{&1}"
               )}
          end
        end

      case Enum.flat_map(steps, &problems/1) do
        [] ->
          {rows, figures} = steps |> Enum.map(&elem(&1, 1)) |> Enum.unzip()

          {:ok,
           %{
             title: journey.title,
             goal: journey.goal,
             proof: journey.proof_line,
             steps: rows,
             figures: Enum.concat(figures)
           }}

        problems ->
          {:error, problems}
      end
    end

    # A step's figure as the payload names it: keyed by the step's number, so the
    # layout prints it after that row; its published bytes by their SHA-256; the
    # step's first `say` as its alt text; and its raster hash, which read-back
    # compares the printed image's pixels with. Its size is bounded before it is
    # decoded.
    defp figure(figure, n, step) do
      max = Keyword.fetch!(@limits, :max_figure_pixels)
      pixels = figure.width * figure.height

      with true <- pixels <= max || {:error, "has #{pixels} pixels, more than #{max}"},
           {:ok, raster} <- AshPaper.Raster.hash(figure.bytes) do
        {:ok,
         %{
           key: "#{n}-#{figure.name}",
           digest: Json.sha256(figure.bytes),
           raster: raster,
           alt: Enum.find_value(step.narration, &(&1.type == :say && &1.text))
         }}
      else
        {:error, reason} ->
          {:error, ["figure #{figure.name} does not print: #{format(reason)}"]}
      end
    end

    defp format(reason) when is_binary(reason), do: reason
    defp format(reason), do: inspect(reason)

    # A say's text as runs: its translated template, with each label strong.
    defp say_runs(%{text: text, labels: labels}, msgid, translate) do
      sentinels =
        Map.new(labels, fn {name, _} -> {String.to_existing_atom(name), sentinel(name)} end)

      with {:ok, template} <- translate.(msgid, sentinels) do
        runs =
          ~r/#{@open}(\w+)#{@close}/u
          |> Regex.split(template, include_captures: true, trim: true)
          |> Enum.map(fn part ->
            case Regex.run(~r/\A#{@open}(\w+)#{@close}\z/u, part) do
              [_, name] -> {:strong, Map.fetch!(labels, name)}
              nil -> part
            end
          end)

        if joined(runs) == text,
          do: {:ok, runs},
          else:
            {:error,
             ["its labels do not fill its text: #{inspect(joined(runs))} is not #{inspect(text)}"]}
      end
    end

    defp sentinel(name), do: @open <> name <> @close

    @doc """
    A step's "what to do" cell: its `say`s in order, one space apart, then each
    note as its kind's word, strong and followed by a full stop, and its text.
    `says` are runs (a list of strings and `{:strong, string}`) or plain strings;
    `notes` are `{word, text}`.
    """
    @spec what_to_do([[String.t() | {:strong, String.t()}] | String.t()], [
            {String.t(), String.t()}
          ]) :: [String.t() | {:strong, String.t()}]
    def what_to_do(says, notes) do
      notes = Enum.map(notes, fn {word, text} -> [{:strong, word <> "."}, " " <> text] end)
      (Enum.map(says, &List.wrap/1) ++ notes) |> Enum.intersperse([" "]) |> Enum.concat()
    end

    defp joined(runs),
      do:
        Enum.map_join(runs, fn
          {:strong, text} -> text
          text -> text
        end)

    @doc """
    The gate a render passes before anything is written: ash_paper's read-back of
    `rendered` against `payload` must be `:passed`, and every block the
    declaration checks (`declaration_problems/5`) must read as the declaration
    resolves now.
    """
    @spec gate(
            Render.Rendered.t(),
            Payload.t(),
            Theme.t(),
            Lock.declared(),
            Manual.t(),
            keyword()
          ) ::
            :ok | {:error, [String.t()]}
    def gate(rendered, payload, theme, declared, manual, opts) do
      name = "manual #{manual.id} (#{payload.locale})"

      bound = Keyword.take(@limits, [:max_figure_pixels])

      case Verify.read_back(rendered.bytes, rendered.marks, payload, [], theme, bound) do
        %{status: :passed} ->
          case Verify.blocks(rendered.bytes, rendered.marks, theme) do
            {:ok, blocks} ->
              case declaration_problems(blocks, declared, manual, to_string(payload.locale), opts) do
                [] -> :ok
                problems -> {:error, problems}
              end

            {:error, reason} ->
              {:error, ["#{name}: the PDF does not read (#{inspect(reason)})"]}
          end

        %{status: status, problems: problems} ->
          {:error,
           [
             "#{name}: read-back is #{status}, not passed"
             | Enum.map(problems, &"  #{inspect(&1)}")
           ]}
      end
    end

    @doc """
    Compares the blocks of a manual's PDF in `locale` (`AshPaper.Verify.blocks/3`)
    with what its declaration resolves to now, without the payload: each journey's
    contents entry (present, since the manual always prints its contents list),
    heading (its title) and goal, and each step's number, persona label and "what
    to do" (`what_to_do/2` over `AshJourneys.L10n.texts/3` and the note words), in
    the order the manual holds them; that each step's figures, and no others,
    follow its row in the order the step declares them; and that the PDF prints no
    other journey or step. Each problem names the manual, locale, journey and
    step. `opts`: `:manifest_opts`.
    """
    @spec declaration_problems(
            Verify.blocks(),
            Lock.declared(),
            Manual.t(),
            String.t(),
            keyword()
          ) ::
            [String.t()]
    def declaration_problems(blocks, declared, manual, locale, opts \\ []) do
      name = "manual #{manual.id} (#{locale})"
      manifest_opts = Keyword.get(opts, :manifest_opts, [])

      journeys =
        manual.journeys
        |> Enum.with_index()
        |> Enum.flat_map(fn {id, i} ->
          journey_problems(blocks, declared[id], manual, locale, manifest_opts, i)
          |> Enum.map(&"#{name}: #{id}#{&1}")
        end)

      extra =
        if Map.has_key?(blocks.blocks, "heading:journeys/#{length(manual.journeys)}"),
          do: ["#{name}: the PDF prints a journey the manual does not hold"],
          else: []

      journeys ++ extra
    end

    defp journey_problems(_blocks, nil, _manual, _locale, _opts, _i), do: [" is not declared"]

    defp journey_problems(
           %{blocks: blocks, order: order},
           %{module: module, ir: ir} = journey,
           manual,
           locale,
           opts,
           i
         ) do
      case L10n.texts(journey, locale, opts) do
        {:ok, texts} ->
          translate = translator(module, locale)
          key = "journeys/#{i}"

          header = [
            same(blocks, "heading:#{key}", texts["title"], ": the heading"),
            same(blocks, "field:#{key}/goal", texts["goal"], ": the goal")
          ]

          steps =
            ir["steps"]
            |> Enum.with_index()
            |> Enum.flat_map(fn {step, r} ->
              for {column, expected} <- cells(step, r, texts, manual, translate),
                  do:
                    same(
                      blocks,
                      "cell:#{key}/steps/#{r}/#{column}",
                      expected,
                      ", step #{step["name"]}: #{column}"
                    )
            end)

          extra =
            if Map.has_key?(blocks, "cell:#{key}/steps/#{length(ir["steps"])}/step"),
              do: [": the PDF prints a step the declaration does not have"],
              else: []

          Enum.reject(header ++ steps ++ [contents(blocks, key)], &is_nil/1) ++
            extra ++ placement(order, ir, key)

        {:error, problems} ->
          Enum.map(problems, &" does not resolve: #{&1}")
      end
    end

    # ash_paper compares the contents list only when the layout prints one, so a manual
    # that must have one asks for each journey's entry itself.
    defp contents(blocks, key) do
      if Map.has_key?(blocks, "contents:#{key}"),
        do: nil,
        else: ": the contents list has no entry for it"
    end

    # The figures the PDF prints after each step's row (before the next row), in
    # the order it prints them, against the figures each step declares.
    defp placement(order, ir, key) do
      row = "row:#{key}/steps/"
      figure = "figure:#{key}/"

      {_row, placed} =
        Enum.reduce(order, {nil, %{}}, fn id, {at, placed} ->
          cond do
            String.starts_with?(id, row) ->
              {String.to_integer(String.replace_prefix(id, row, "")), placed}

            String.starts_with?(id, figure) ->
              shown = String.replace_prefix(id, figure, "")
              {at, Map.update(placed, at, [shown], &(&1 ++ [shown]))}

            true ->
              {at, placed}
          end
        end)

      before =
        if Map.has_key?(placed, nil),
          do: [": the PDF prints a figure before its first step"],
          else: []

      steps =
        for {step, r} <- Enum.with_index(ir["steps"]),
            declared =
              for(%{"type" => "figure", "name" => name} <- step["body"], do: "#{r + 1}-#{name}"),
            shown = Map.get(placed, r, []),
            shown != declared,
            do:
              ", step #{step["name"]}: the figures after its row are #{inspect(shown)}; " <>
                "the declaration says #{inspect(declared)}"

      before ++ steps
    end

    # What each cell of a step's row says by the declaration, resolved now.
    defp cells(step, r, texts, manual, translate) do
      narration = Enum.with_index(step["narration"], 1)

      says =
        for {%{"type" => "say"}, n} <- narration, do: texts["#{step["name"]}.narration.#{n}"]

      notes =
        for {%{"type" => "note", "kind" => kind}, n} <- narration,
            do:
              {resolved(translate, Map.fetch!(Manual.strings(), String.to_existing_atom(kind))),
               texts["#{step["name"]}.narration.#{n}"]}

      [
        {"step", Integer.to_string(r + 1)},
        {"who", resolved(translate, Map.fetch!(manual.personas, step["as"]))},
        {"what_to_do", joined(what_to_do(says, notes))}
      ]
    end

    defp resolved(translate, msgid) do
      case translate.(msgid, %{}) do
        {:ok, text} -> text
        {:error, _problems} -> msgid
      end
    end

    defp same(blocks, id, expected, what) do
      case blocks[id] do
        %{text: text} when is_binary(text) ->
          if Verify.squash(text) == Verify.squash(expected),
            do: nil,
            else: "#{what} reads #{inspect(text)}; the declaration says #{inspect(expected)}"

        _missing ->
          "#{what} is not in the PDF"
      end
    end

    # Translates a msgid of the journeys' module into the journey locale `locale`.
    defp translator(module, locale) do
      backend = Info.gettext(module)
      gettext_locale = Info.gettext_locale(module, locale)
      &L10n.text(backend, &1, &2, gettext_locale)
    end
  end
end

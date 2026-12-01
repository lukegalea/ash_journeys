defmodule AshJourneys.Manual do
  @moduledoc """
  Declares manuals: books that hold proven journeys in a chosen order.

      defmodule MyApp.Manuals do
        use AshJourneys.Manual

        manual :administrators do
          title "Administering people"
          journeys [:revoke_a_leavers_access, :create_and_rename_a_team]
          locales [:en, :fr]
          persona :admin, "Administrator"
          persona :leaver, "The person leaving"
        end
      end

  A manual is a projection, like the documentation pages (`AshJourneys.Export`):
  it says only what approved runs prove. It holds journeys by id, from the modules
  `config :ash_journeys, journeys: [...]` names, and the host lists its manual
  modules in `config :ash_journeys, manuals: [...]`. A journey names a persona
  (`persona :leaver, :member`) but never says how a reader calls it, so a manual
  gives each persona its journeys name a label. `AshJourneys.Manual.Verifier`
  checks the declaration when the module compiles.

  ## Its text

  The title and the persona labels are msgids in the `journeys` domain, beside
  the journeys' own, and so are the manual's fixed strings (`strings/0`): the
  step table's column headers, a word for each kind of note, and the proof line.
  `mix ash_journeys.gettext.extract` collects them, and its `--check-translated`
  covers them. They are translated by the Gettext backend the manual's journeys
  share (the verifier requires one).

  ## Its content

  `content/5` is a manual in one locale as plain data: its title and strings, then
  each journey as `AshJourneys.Index.guide/5` gives it, with each step's persona
  label and each figure's published bytes (`AshJourneys.Export.published_figure/4`).
  A journey's text is what its approved run recorded (`AshJourneys.Manifest`'s
  `texts`), never a fresh resolution. When any journey is not proven in the
  locale, the whole manual is refused with every reason: there is no partial
  manual.

  ## Its hash

  `hash/1` is the SHA-256 of the RFC 8785 canonical JSON of the declaration (id,
  title, journeys, locales, persona labels) and the fixed strings' msgids, so a
  change to any of them gives a new hash. It does not cover the journeys: they
  have their own hashes and approved runs.

  Rendering a manual is not this module's concern: it carries no rendering types.
  The PDF is `AshJourneys.Manual.Paper`'s (`mix ash_journeys.manual`), which
  compiles only when the optional ash_paper is present.
  """

  use Spark.Dsl, default_extensions: [extensions: [AshJourneys.Manual.Dsl]]

  alias AshJourneys.{Export, Index, Info, L10n, Lock, Manifest}

  @format 1

  @strings %{
    step: "Step",
    who: "Who",
    what_to_do: "What to do",
    info: "Note",
    tip: "Tip",
    warning: "Warning",
    proof: "Every step passed on its first attempt in run %{run}, at commit %{commit}."
  }

  @impl Spark.Dsl
  def handle_opts(_opts) do
    quote do
      @persist {:configured_journeys, Application.compile_env(:ash_journeys, :journeys, [])}
    end
  end

  @typedoc "A declared manual (`declared/1`); every name and locale is a string."
  @type t :: %{
          module: module(),
          id: String.t(),
          title: String.t(),
          journeys: [String.t()],
          locales: [String.t()],
          personas: %{String.t() => String.t()},
          hash: String.t()
        }

  @typedoc """
  A manual in one locale (`content/5`): its `title` and `strings` (`strings/0`
  but the proof line, translated, by key) in that locale, and each journey in
  order.
  """
  @type content :: %{
          id: String.t(),
          locale: String.t(),
          hash: String.t(),
          title: String.t(),
          strings: %{atom() => String.t()},
          journeys: [journey()]
        }

  @typedoc """
  A proven journey in a manual: `AshJourneys.Index.guide/5`'s map, with its
  `proof_line` (the `"proof"` string filled in from `proof`), and each step with
  its `persona` label and each figure with its published `bytes` and their
  `raster_sha256` (`AshJourneys.Raster.hash/1`). A figure's `digest` stays the
  approved file's, the name `mix ash_journeys.export` publishes it under.
  """
  @type journey :: %{
          required(:proof_line) => String.t(),
          required(:steps) => [
            %{
              required(:persona) => String.t(),
              required(:figures) => [
                %{
                  name: String.t(),
                  digest: String.t(),
                  width: pos_integer(),
                  height: pos_integer(),
                  bytes: binary(),
                  raster_sha256: String.t()
                }
              ],
              optional(atom()) => term()
            }
          ],
          optional(atom()) => term()
        }

  @doc """
  The manual's fixed strings, by key, as msgids: the step table's column headers
  (`:step`, `:who`, `:what_to_do`), the word for each kind of note (`:info`,
  `:tip`, `:warning`), and the proof line (`:proof`, with `%{run}` and
  `%{commit}`, the first 12 characters of the commit).
  """
  @spec strings() :: %{atom() => String.t()}
  def strings, do: @strings

  @doc """
  The manuals the host names in `config :ash_journeys, manuals: [...]`, as
  `declared/1` gives them.
  """
  @spec declared() :: {:ok, %{String.t() => t()}} | {:error, [String.t()]}
  def declared, do: declared(Application.get_env(:ash_journeys, :manuals, []))

  @doc """
  The manuals `modules` declare (each a module using `AshJourneys.Manual`), by id.
  Two declarations of one id are a problem.
  """
  @spec declared([module()]) :: {:ok, %{String.t() => t()}} | {:error, [String.t()]}
  def declared(modules) do
    {manuals, problems} =
      Enum.flat_map_reduce(modules, [], fn module, problems ->
        if manual_module?(module),
          do: {Enum.map(AshJourneys.Manual.Info.manuals(module), &build(module, &1)), problems},
          else: {[], problems ++ ["#{inspect(module)} does not use AshJourneys.Manual"]}
      end)

    duplicates =
      for {id, [_, _ | _] = repeats} <- Enum.group_by(manuals, & &1.id),
          do:
            "manual #{id} is declared by #{Enum.map_join(repeats, " and ", &inspect(&1.module))}"

    case problems ++ Enum.sort(duplicates) do
      [] -> {:ok, Map.new(manuals, &{&1.id, &1})}
      problems -> {:error, problems}
    end
  end

  defp manual_module?(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :spark_dsl_config, 0) and
      AshJourneys.Manual.Dsl in Spark.extensions(module)
  end

  defp build(module, manual) do
    built = %{
      module: module,
      id: Atom.to_string(manual.name),
      title: manual.title,
      journeys: Enum.map(manual.journeys, &Atom.to_string/1),
      locales: Enum.map(manual.locales, &Atom.to_string/1),
      personas: Map.new(manual.personas, &{Atom.to_string(&1.name), &1.label})
    }

    Map.put(built, :hash, hash(built))
  end

  @doc "The manual's content hash (see the moduledoc)."
  @spec hash(map()) :: String.t()
  def hash(manual) do
    %{
      "format" => @format,
      "id" => manual.id,
      "title" => manual.title,
      "journeys" => manual.journeys,
      "locales" => manual.locales,
      "personas" => manual.personas,
      "strings" => Map.new(@strings, fn {key, msgid} -> {Atom.to_string(key), msgid} end)
    }
    |> Jcs.encode()
    |> AshJourneys.Json.sha256()
  end

  @doc """
  Every msgid the `manuals` say (their titles, persona labels and the fixed
  strings), with the source files of the modules that declare them, as
  `AshJourneys.L10n.messages/1` gives a journey's.
  """
  @spec messages(%{String.t() => t()}) :: %{String.t() => [String.t()]}
  def messages(manuals) do
    manuals
    |> Enum.flat_map(fn {_id, manual} ->
      file = source(manual.module)
      for msgid <- msgids(manual), do: {msgid, file}
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {msgid, files} -> {msgid, files |> Enum.uniq() |> Enum.sort()} end)
  end

  defp msgids(manual) do
    labels = for {_name, label} <- Enum.sort(manual.personas), do: label
    strings = for {_key, msgid} <- Enum.sort(@strings), do: msgid
    Enum.uniq([manual.title | labels] ++ strings)
  end

  defp source(module) do
    module.module_info(:compile)
    |> Keyword.fetch!(:source)
    |> to_string()
    |> Path.relative_to_cwd()
  end

  @doc """
  The msgids a manual's locale has no translation for, as `{manual id, locale,
  msgid}`, as `AshJourneys.L10n.untranslated/2` finds a journey's: every locale
  except `source`, in the Gettext backend the manual's journeys (`declared`)
  share. A manual none of whose journeys is declared, or whose journeys have no
  backend, has nothing to translate.
  """
  @spec untranslated(%{String.t() => t()}, Lock.declared(), String.t()) ::
          [{String.t(), String.t(), String.t()}]
  def untranslated(manuals, declared, source) do
    for {id, manual} <- Enum.sort(manuals),
        {:ok, module} <- [host(manual, declared)],
        backend = Info.gettext(module),
        backend != nil,
        locale <- manual.locales,
        locale != source,
        msgid <- msgids(manual),
        not L10n.translated?(backend, Info.gettext_locale(module, locale), msgid),
        do: {id, locale, msgid}
  end

  # The module of the manual's first declared journey: its Gettext backend and
  # locale mapping translate the manual (the verifier requires them shared).
  defp host(manual, declared) do
    case Enum.find(manual.journeys, &Map.has_key?(declared, &1)) do
      nil -> :error
      id -> {:ok, declared[id].module}
    end
  end

  @doc """
  The manual `manual` (from `declared/1`) in `locale`, under the project root
  `root`, as plain data (`t:content/0`), from the `declared` journeys
  (`AshJourneys.Lock.declared/1`) and the lock.

  It refuses the whole manual, with every reason, when the manual is not made in
  `locale`, when a journey it holds is not declared, or is not proven in `locale`
  (`AshJourneys.Lock.verify/6`: unapproved, unrecorded, stale, altered or
  drifted), when a persona has no label, or when the backend has no translation
  in `locale` of one of the manual's own strings. `opts`: `:manifest_opts`, the
  `AshA2ui.Manifest` options the surfaces render with.
  """
  @spec content(Path.t(), Lock.declared(), t(), String.t(), keyword()) ::
          {:ok, content()} | {:error, [String.t()]}
  def content(root, declared, manual, locale, opts \\ []) do
    with :ok <- made_in(manual, locale),
         {:ok, lock} <- Lock.read(root),
         {:ok, t} <- translator(manual, declared, locale) do
      title = t.(manual.title, %{})
      labels = Map.new(manual.personas, fn {name, msgid} -> {name, t.(msgid, %{})} end)

      strings =
        Map.new(Map.delete(@strings, :proof), fn {key, msgid} -> {key, t.(msgid, %{})} end)

      journeys =
        Enum.map(manual.journeys, fn id ->
          with {:ok, journey} <- journey(root, lock, declared, manual, id, locale, opts),
               {:ok, line} <- proof_line(t, journey.proof) do
            {:ok, Map.put(journey, :proof_line, line)}
          end
        end)

      results = [title | Map.values(labels)] ++ Map.values(strings) ++ journeys

      case missing(manual, declared, locale) ++ Enum.flat_map(results, &problems/1) do
        [] ->
          labels = Map.new(labels, fn {name, {:ok, label}} -> {name, label} end)

          {:ok,
           %{
             id: manual.id,
             locale: locale,
             hash: manual.hash,
             title: elem(title, 1),
             strings: Map.new(strings, fn {key, {:ok, text}} -> {key, text} end),
             journeys: Enum.map(journeys, fn {:ok, journey} -> label(journey, labels) end)
           }}

        problems ->
          {:error, Enum.uniq(problems)}
      end
    end
  end

  defp problems({:ok, _}), do: []
  defp problems({:error, problems}), do: problems

  defp made_in(manual, locale) do
    if locale in manual.locales,
      do: :ok,
      else:
        {:error,
         [
           "manual #{manual.id} is not made in #{locale} (it is made in #{Enum.join(manual.locales, ", ")})"
         ]}
  end

  # Translates a msgid of the manual into `locale`, with the backend and locale
  # mapping of its journeys.
  defp translator(manual, declared, locale) do
    case host(manual, declared) do
      {:ok, module} ->
        backend = Info.gettext(module)
        gettext_locale = Info.gettext_locale(module, locale)
        {:ok, &L10n.text(backend, &1, &2, gettext_locale)}

      :error ->
        {:error, ["manual #{manual.id} (#{locale}): none of its journeys is declared"]}
    end
  end

  defp missing(manual, declared, locale) do
    for {id, ^locale, msgid} <-
          untranslated(%{manual.id => manual}, declared, L10n.source_locale()),
        do: "manual #{id} (#{locale}): #{inspect(msgid)} has no translation"
  end

  defp proof_line(t, %{run_id: run, commit: commit}),
    do:
      t.(@strings.proof, %{run: run, commit: binary_part(commit, 0, min(12, byte_size(commit)))})

  defp journey(root, lock, declared, manual, id, locale, opts) do
    case declared[id] do
      nil ->
        {:error,
         ["#{id} (#{locale}): no module in config :ash_journeys, journeys: [...] declares it"]}

      journey ->
        case Index.guide(root, lock, journey, locale, opts) do
          %{status: :proven} = guide ->
            with {:ok, steps} <- steps(root, manual, guide, lock.journeys[id][locale], locale),
                 do: {:ok, %{guide | steps: steps}}

          %{status: refusal, reasons: reasons} ->
            {:error, Enum.map(reasons, &"#{id} (#{locale}) is #{refusal}: #{&1}")}
        end
    end
  end

  defp steps(root, manual, guide, entry, locale) do
    steps =
      for step <- guide.steps do
        labelled =
          if Map.has_key?(manual.personas, step.as),
            do: [],
            else: [
              "#{guide.id} (#{locale}): manual #{manual.id} has no label for persona #{step.as}"
            ]

        figures =
          for figure <- step.figures do
            approved = Map.fetch!(entry.figures, Manifest.figure_key(step.name, figure.name))

            case Export.published_figure(root, guide.id, locale, approved) do
              {:ok, published} ->
                {:ok, Map.merge(figure, Map.take(published, [:bytes, :raster_sha256]))}

              {:error, reason} ->
                {:error,
                 ["#{guide.id} (#{locale}): figure #{step.name}.#{figure.name} #{reason}"]}
            end
          end

        case labelled ++ Enum.flat_map(figures, &problems/1) do
          [] -> {:ok, %{step | figures: Enum.map(figures, &elem(&1, 1))}}
          problems -> {:error, problems}
        end
      end

    case Enum.flat_map(steps, &problems/1) do
      [] -> {:ok, Enum.map(steps, &elem(&1, 1))}
      problems -> {:error, problems}
    end
  end

  defp label(journey, labels) do
    Map.update!(journey, :steps, fn steps ->
      Enum.map(steps, &Map.put(&1, :persona, Map.fetch!(labels, &1.as)))
    end)
  end
end

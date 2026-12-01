defmodule Mix.Tasks.AshJourneys.Manual do
  @shortdoc "Renders each configured manual as a PDF per locale, or checks the committed ones"
  @moduledoc """
  `mix ash_journeys.manual [--check]`

  Renders every manual in `config :ash_journeys, manuals: [...]`
  (`AshJourneys.Manual`) in each locale it is made in, as
  `priv/journeys/manuals/<manual>/<locale>.pdf`, and writes
  `priv/journeys/manuals.lock.json` (`AshJourneys.Manual.Lock`), with the theme
  `config :ash_journeys, manual_theme: {module, function, args}` returns.

  A manual is derived, never approved: it holds only journeys an approved run
  still proves, in the text that run recorded. Each PDF is read back by ash_paper,
  which must pass, and then each step, heading and goal it prints must read as
  the declaration resolves now (`AshJourneys.Manual.Paper`). When any manual or
  locale is refused, nothing is written and the task exits non-zero with every
  reason.

  With `--check` it writes nothing: it makes every manual again and fails, naming
  each difference, when a PDF's bytes or any field of the lock is not what it
  makes now: after a journey is approved again, or the manual's declaration, the
  theme, the layout, the schema or ash_paper's pins change, or when a PDF or the
  lock was edited.

  It needs ash_paper, an optional dependency of ash_journeys:

      {:ash_paper, github: "lukegalea/ash_paper", ref: "<the ref ash_journeys pins>"}
  """

  use Mix.Task

  @compile {:no_warn_undefined, AshJourneys.Manual.Paper}

  @impl true
  def run(args) do
    check? =
      case OptionParser.parse(args, strict: [check: :boolean]) do
        {opts, [], []} -> opts[:check] || false
        _ -> Mix.raise("usage: mix ash_journeys.manual [--check]")
      end

    declared = Mix.AshJourneys.declared!()
    paper!()
    manuals = Mix.AshJourneys.manuals!()
    root = File.cwd!()

    opts =
      if manuals == %{} do
        [theme: nil]
      else
        case AshJourneys.Manual.Paper.theme() do
          {:ok, theme} -> [theme: theme]
          {:error, problems} -> Mix.AshJourneys.refuse!("ash_journeys.manual", problems)
        end
      end

    if check?,
      do: check(root, declared, manuals, opts),
      else: write(root, declared, manuals, opts)
  end

  defp write(root, declared, manuals, opts) do
    case AshJourneys.Manual.Paper.generate(root, declared, manuals, opts) do
      {:ok, made} ->
        AshJourneys.Manual.Paper.write!(root, made)

        lines =
          for %{entry: entry} <- made,
              do:
                "  priv/journeys/#{entry["file"]}: #{entry["pages"]} page(s), " <>
                  "sha256 #{entry["pdf_sha256"]}"

        Mix.shell().info(
          Enum.join(["ash_journeys.manual: #{length(made)} PDF(s) written" | lines], "\n")
        )

      {:error, problems} ->
        Mix.AshJourneys.refuse!("ash_journeys.manual: nothing was written", problems)
    end
  end

  defp check(root, declared, manuals, opts) do
    case AshJourneys.Manual.Paper.check(root, declared, manuals, opts) do
      :ok ->
        count = manuals |> Map.values() |> Enum.map(&length(&1.locales)) |> Enum.sum()

        Mix.shell().info(
          "ash_journeys.manual: #{count} PDF(s) are what their manuals, journeys and theme make"
        )

      {:error, problems} ->
        Mix.AshJourneys.refuse!(
          "ash_journeys.manual: the manuals are not what they make now; run mix ash_journeys.manual",
          problems
        )
    end
  end

  # The adapter compiles only when an ash_paper with figures is present. A project whose
  # ash_journeys was compiled before ash_paper arrived keeps that build until it is recompiled.
  defp paper! do
    cond do
      Code.ensure_loaded?(AshJourneys.Manual.Paper) ->
        :ok

      Code.ensure_loaded?(AshPaper.Raster) ->
        Mix.raise(
          "ash_journeys.manual: ash_journeys was compiled before ash_paper was available; " <>
            "run mix deps.compile ash_journeys --force"
        )

      Code.ensure_loaded?(AshPaper.Render) ->
        Mix.raise(
          "ash_journeys.manual needs an ash_paper with figures; this project's is older: " <>
            ~s(declare {:ash_paper, github: "lukegalea/ash_paper", ref: "<the ref ash_journeys pins>"})
        )

      true ->
        Mix.raise(
          "ash_journeys.manual needs ash_paper, an optional dependency: add " <>
            ~s({:ash_paper, github: "lukegalea/ash_paper", ref: "<the ref ash_journeys pins>"}) <>
            " to your deps"
        )
    end
  end
end

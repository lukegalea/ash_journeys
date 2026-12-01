defmodule AshJourneys.Test.Runs do
  @moduledoc """
  Writes runs to disk the way a runner would: a passing, fully measured manifest for
  a declared journey, and a figure file for every figure it declares. Tests then
  break one thing at a time.
  """

  alias AshJourneys.{CiJob, Json, L10n, Lock, Manifest, Raster, Run}
  alias AshJourneys.Manifest.{Figure, Step}

  @browser %{name: "chromium", version: "141.0.7390.37", executable: "/opt/chromium/chrome"}
  @commit "0123456789abcdef0123456789abcdef01234567"
  @tree "fedcba9876543210fedcba9876543210fedcba98"

  def browser, do: @browser

  @doc "The commit every manifest these helpers write records, and its tree."
  def commit, do: @commit
  def tree, do: @tree

  @doc """
  A CI lookup (`t:AshJourneys.CiJob.lookup/0`) that finds, for any CI run, a job
  named `"Journeys"` that concluded `success` on its first attempt, with `fields`
  overriding what it finds.
  """
  def ci(fields \\ []) do
    fn run_id, _commit ->
      {:ok,
       struct!(
         CiJob,
         Keyword.merge(
           [
             run_id: run_id,
             job: "Journeys",
             job_id: 7,
             conclusion: "success",
             attempt: 1,
             tree: @tree
           ],
           fields
         )
       )}
    end
  end

  @doc """
  What GitHub answers `gh api` about CI run `run_id`, by path under
  `repos/{owner}/{repo}/`: the run, whose head is `commit/0` with `tree/0`, and its
  jobs, a cancelled `"Compile"` job and a `"Journeys"` job with `journeys`'s
  fields (by default it concluded `success` on attempt 1).
  """
  def github(run_id, journeys \\ %{}) do
    jobs = [
      %{
        "id" => 11,
        "name" => "Compile",
        "status" => "completed",
        "conclusion" => "cancelled",
        "run_attempt" => 1
      },
      Map.merge(
        %{
          "id" => 12,
          "name" => "Journeys",
          "status" => "completed",
          "conclusion" => "success",
          "run_attempt" => 1
        },
        journeys
      )
    ]

    %{
      "actions/runs/#{run_id}" =>
        Jason.encode!(%{
          "id" => run_id,
          "conclusion" => "cancelled",
          "head_sha" => @commit,
          "head_commit" => %{"id" => @commit, "tree_id" => @tree}
        }),
      "actions/runs/#{run_id}/jobs?filter=latest&per_page=100&page=1" =>
        Jason.encode!(%{"total_count" => length(jobs), "jobs" => jobs})
    }
  end

  @doc """
  A `gh` for `AshJourneys.CiJob.fetch/4` answering from `responses` (path =>
  body). Any other path fails, as `gh api` does for a 404.
  """
  def gh(responses) do
    fn ["repos/{owner}/{repo}/" <> path] ->
      case Map.fetch(responses, path) do
        {:ok, body} -> {:ok, body}
        :error -> {:error, "gh api repos/{owner}/{repo}/#{path} exited 1: HTTP 404: Not Found"}
      end
    end
  end

  @doc """
  Rewrites the lock under `root` as format 1 wrote it, before the lock recorded
  each run's CI job: the format a host that approved runs then still has.
  """
  def downgrade_lock!(root) do
    {:ok, map} = root |> Lock.path() |> File.read!() |> Jason.decode()

    old =
      map
      |> Map.put("format", 1)
      |> Map.update!("journeys", fn journeys ->
        Map.new(journeys, fn {id, locales} ->
          {id, Map.new(locales, fn {locale, entry} -> {locale, Map.delete(entry, "ci")} end)}
        end)
      end)

    File.write!(Lock.path(root), Json.encode!(old))
  end

  @doc """
  Writes a `gh` executable under `root` that answers `gh api` from `responses` as
  `gh/1` does, and puts it first on `PATH` until the test exits. For tests of the
  mix tasks, which run the real `gh`.
  """
  def fake_gh!(root, responses) do
    bin = Path.join(root, "fake-bin")
    File.mkdir_p!(bin)

    for {path, body} <- responses do
      File.write!(Path.join(bin, :erlang.phash2(path) |> Integer.to_string()), body)
    end

    cases =
      Enum.map_join(responses, "\n", fn {path, _body} ->
        "  'repos/{owner}/{repo}/#{path}') cat \"$(dirname \"$0\")/#{:erlang.phash2(path)}\" ;;"
      end)

    script = Path.join(bin, "gh")

    File.write!(script, """
    #!/bin/sh
    case "$2" in
    #{cases}
      *) echo "HTTP 404: Not Found ($2)" >&2; exit 1 ;;
    esac
    """)

    File.chmod!(script, 0o755)
    path = System.get_env("PATH")
    System.put_env("PATH", bin <> ":" <> path)
    ExUnit.Callbacks.on_exit(fn -> System.put_env("PATH", path) end)
    bin
  end

  @doc "A fresh project root under the test's tmp dir."
  def root(context) do
    root =
      Path.join(
        System.tmp_dir!(),
        "ash_journeys_#{context.test |> :erlang.phash2()}_#{System.unique_integer([:positive])}"
      )

    File.rm_rf!(root)
    File.mkdir_p!(root)
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(root) end)
    root
  end

  @doc "The declared journeys of the test fixtures (the offboarding ones by default)."
  def declared(modules \\ [AshJourneys.Test.Offboarding]) do
    {:ok, declared} = Lock.declared(modules)
    declared
  end

  @doc """
  A solid-colour raster with an optional set of `{x, y, rgba}` pixel overrides, so
  two figures can differ by an exact number of pixels.
  """
  def raster(width \\ 40, height \\ 30, overrides \\ [], colour \\ <<20, 40, 60, 255>>) do
    rgba =
      for y <- 0..(height - 1), x <- 0..(width - 1), into: <<>> do
        Enum.find_value(overrides, colour, fn {ox, oy, pixel} ->
          if {ox, oy} == {x, y}, do: pixel
        end)
      end

    %Raster{width: width, height: height, rgba: rgba}
  end

  @doc """
  The manifest a passing run of `journey` in `locale` records, for `rasters`
  (figure key => raster), on surfaces rendered with `manifest_opts`. Each figure's
  file is named after its key, and each record a `submit … as:` binds is
  `"rec-<binding>"`.
  """
  def manifest(declared, run_id, journey, locale, rasters, manifest_opts \\ []) do
    %{ir: ir, hash: hash} = declared[journey]
    {:ok, texts} = L10n.texts(declared[journey], locale, manifest_opts)

    steps =
      ir["steps"]
      |> Enum.with_index()
      |> Enum.map(fn {step, index} ->
        traced? = Enum.any?(step["body"], &(&1["type"] == "expect" and &1["trace"] != []))

        figures =
          for %{"type" => "figure"} = figure <- step["body"] do
            key = Manifest.figure_key(step["name"], figure["name"])
            raster = Map.fetch!(rasters, key)

            %Figure{
              name: figure["name"],
              file: key <> ".png",
              file_sha256: Json.sha256(Raster.encode(raster)),
              raster_sha256: Raster.hash(raster),
              width: raster.width,
              height: raster.height,
              settled: true,
              highlight: if(figure["highlight"], do: %{x: 0, y: 4, width: 40, height: 8})
            }
          end

        %Step{
          name: step["name"],
          actor: step["as"],
          label: "#{index + 1}. #{step["name"]}",
          status: :passed,
          attempts: 1,
          cursor: %{from: index * 3, to: index * 3 + 3},
          correlation_id: if(traced?, do: "corr-#{index}"),
          span_ids: if(traced?, do: ["span-#{index}-a", "span-#{index}-b"], else: []),
          figures: figures,
          bound:
            for(
              %{"type" => "submit", "as" => name} <- step["body"],
              name != nil,
              into: %{},
              do: {name, "rec-#{name}"}
            ),
          tasks:
            for(
              %{"type" => "task"} = task <- step["body"],
              do: %{
                process: task["process"],
                task: task["task"],
                state: String.to_existing_atom(task["state"]),
                subject: task["subject"],
                instance: "inst-#{task["subject"]}"
              }
            ),
          shown:
            for(%{"type" => "shows", "shows" => shows} <- step["body"], shown <- shows, do: shown)
        }
      end)

    %Manifest{
      run_id: run_id,
      commit: @commit,
      journey: journey,
      version: ir["version"],
      declaration_hash: hash,
      locale: locale,
      environment: :test,
      browser: @browser,
      framing: %{
        "viewport" => %{"width" => 1280, "height" => 800},
        "device_scale_factor" => 1,
        "reduced_motion" => "reduce"
      },
      retries: 0,
      texts: texts,
      status: :passed,
      steps: steps
    }
  end

  @doc "The figure keys `journey` declares."
  def figure_keys(declared, journey) do
    for step <- declared[journey].ir["steps"],
        %{"type" => "figure"} = figure <- step["body"],
        do: Manifest.figure_key(step["name"], figure["name"])
  end

  @doc "One raster per declared figure of `journey`, all alike."
  def rasters(declared, journey, raster \\ raster()),
    do: Map.new(figure_keys(declared, journey), &{&1, raster})

  @doc """
  Writes a candidate: the manifest (after `edit`) and one figure file per key of
  `rasters`, its texts resolved with `manifest_opts`. Returns the candidate
  directory.
  """
  def write!(root, declared, run_id, journey, locale, opts \\ []) do
    rasters = Keyword.get_lazy(opts, :rasters, fn -> rasters(declared, journey) end)
    edit = Keyword.get(opts, :edit, & &1)
    manifest_opts = Keyword.get(opts, :manifest_opts, [])

    manifest =
      declared |> manifest(run_id, journey, locale, rasters, manifest_opts) |> edit.()

    dir = Run.candidate_dir(root, run_id, journey, locale)
    Manifest.write!(manifest, dir)

    for {key, raster} <- rasters,
        do: File.write!(Path.join(dir, key <> ".png"), Raster.encode(raster))

    dir
  end

  @doc "Changes the step named `name` with `fun`."
  def step(manifest, name, fun) do
    %{manifest | steps: Enum.map(manifest.steps, &if(&1.name == name, do: fun.(&1), else: &1))}
  end

  @doc "Changes the figure named `figure` of step `name` with `fun`."
  def figure(manifest, name, figure, fun) do
    step(manifest, name, fn step ->
      %{step | figures: Enum.map(step.figures, &if(&1.name == figure, do: fun.(&1), else: &1))}
    end)
  end

  @doc """
  Every hash the lock records is the exact hash of the published file it names:
  the tolerance never reaches a recorded hash.
  """
  def assert_lock_is_exact!(root) do
    {:ok, lock} = Lock.read(root)

    for {journey, locales} <- lock.journeys, {locale, entry} <- locales do
      dir = Lock.approved_dir(root, locale, journey)
      manifest_bytes = File.read!(Path.join(dir, Manifest.file_name()))
      true = Json.sha256(manifest_bytes) == entry.manifest_sha256

      for {_key, figure} <- entry.figures do
        bytes = File.read!(Path.join(dir, figure.file))
        true = Json.sha256(bytes) == figure.file_sha256
        {:ok, raster} = Raster.decode(bytes)
        true = Raster.hash(raster) == figure.raster_sha256
      end
    end

    lock
  end
end

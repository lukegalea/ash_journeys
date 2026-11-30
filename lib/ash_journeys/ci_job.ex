defmodule AshJourneys.CiJob do
  @moduledoc """
  The CI job an approved run came from, and the rule that job must meet.

  A run is approved only from CI. Its id names the CI run, as `ci-<run id>` (the
  `JOURNEYS_RUN_ID` a host's workflow sets), and the one job that walked the
  journeys must have concluded `success` on its first attempt. The run's other
  jobs and its overall conclusion do not count: a cancelled sibling job, or a
  cancelled run, is fine. A job that was run again is not, even when it passed:
  its earlier attempt was a retry.

  The lock records, for each approved run (`AshJourneys.Lock`):

    * `run_id`: the CI run's id;
    * `job` and `job_id`: the job's name and id;
    * `conclusion`: how the job concluded;
    * `attempt`: the run attempt the job concluded on;
    * `tree`: the git tree of the commit the run tested.

  The tree, not the commit, names the code that was tested. A squash merge
  rewrites commits but keeps trees, so a check that compares an approved run with
  a branch compares trees, never whether a commit is reachable.

  `fetch/4` reads these from GitHub Actions with the `gh` CLI, for the repository
  of the current directory (or `GH_REPO`). `mix ash_journeys.approve` calls it for
  the job `config :ash_journeys, ci_job: "<job name>"` names, and `problems/2`
  says whether what it found is approvable. Nothing that could not be read is
  approvable: every failure to read is a problem, never a default.
  """

  alias AshJourneys.Json

  @enforce_keys [:run_id, :job, :job_id, :conclusion, :attempt, :tree]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          run_id: pos_integer(),
          job: String.t(),
          job_id: pos_integer(),
          conclusion: String.t(),
          attempt: pos_integer(),
          tree: String.t()
        }

  @typedoc """
  Looks up the CI job of CI run `run_id`, which tested `commit`. `fetch/4`, with
  the job name bound, is one.
  """
  @type lookup :: (pos_integer(), String.t() -> {:ok, t()} | {:error, [String.t()]})

  @typedoc "Runs `gh api <args>`, giving the response body or why it failed."
  @type gh :: ([String.t()] -> {:ok, binary()} | {:error, String.t()})

  @object_id ~r/\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/

  @doc """
  The CI run id a run id names: `ci-<run id>`. Any other run id is not a CI run,
  so it is not approvable.
  """
  @spec run_id(String.t()) :: {:ok, pos_integer()} | {:error, [String.t()]}
  def run_id(run) do
    with "ci-" <> digits <- run,
         {id, ""} when id > 0 <- Integer.parse(digits) do
      {:ok, id}
    else
      _ ->
        {:error,
         [
           "run #{run} is not a CI run; approve a run from CI, whose id is ci-<CI run id>"
         ]}
    end
  end

  @doc """
  Every reason `job` does not let run `run` be approved; `[]` when it does. `nil`
  is a run whose CI job was never recorded (a lock entry written before the lock
  recorded one).
  """
  @spec problems(t() | nil, String.t()) :: [String.t()]
  def problems(nil, run),
    do: [
      "CI provenance unrecorded: nothing records that run #{run} passed CI on its first " <>
        "attempt; approve a run from CI again"
    ]

  def problems(%__MODULE__{} = job, run) do
    [
      if("ci-#{job.run_id}" != run,
        do: "the CI job #{describe(job)} is of CI run #{job.run_id}, not of run #{run}"
      ),
      if(job.conclusion != "success",
        do:
          "the CI job #{describe(job)} concluded #{job.conclusion}; only a job that concluded " <>
            "success is approvable"
      ),
      if(job.attempt != 1,
        do:
          "the CI job #{describe(job)} concluded on attempt #{job.attempt}; only a job that " <>
            "passed on its first attempt is approvable"
      )
    ]
    |> Enum.reject(&is_nil/1)
  end

  @doc "A job as `\"<name>\" (job <id> of CI run <run id>)`."
  @spec describe(t()) :: String.t()
  def describe(%__MODULE__{} = job),
    do: "#{inspect(job.job)} (job #{job.job_id} of CI run #{job.run_id})"

  @doc """
  Reads, from GitHub Actions, the job named `name` of CI run `run_id`, which
  tested `commit`.

  The job is the run's latest attempt of it, so a job that was run again reads
  with that attempt. `commit` must be the run's head commit or have the same tree,
  and the job must have concluded. `gh` runs `gh api` (the default runs the `gh`
  CLI). Whether the job is approvable is `problems/2`'s question: this only reads.
  """
  @spec fetch(pos_integer(), String.t(), String.t(), gh()) :: {:ok, t()} | {:error, [String.t()]}
  def fetch(run_id, commit, name, gh \\ &gh/1) do
    with :ok <- object_id(commit, "the run's commit"),
         {:ok, run} <- api(gh, "actions/runs/#{run_id}"),
         {:ok, head, tree} <- head(run, run_id),
         :ok <- same_tree(gh, commit, head, tree, run_id),
         {:ok, jobs} <- jobs(gh, run_id, 1, []),
         {:ok, job} <- the_job(jobs, name, run_id) do
      {:ok,
       %__MODULE__{
         run_id: run_id,
         job: name,
         job_id: job["id"],
         conclusion: job["conclusion"],
         attempt: job["run_attempt"],
         tree: tree
       }}
    end
  end

  defp head(%{"head_sha" => head, "head_commit" => %{"tree_id" => tree}}, run_id) do
    with :ok <- object_id(head, "CI run #{run_id}'s head commit"),
         :ok <- object_id(tree, "CI run #{run_id}'s tree"),
         do: {:ok, head, tree}
  end

  defp head(_run, run_id), do: {:error, ["CI run #{run_id} names no head commit and tree"]}

  defp same_tree(_gh, head, head, _tree, _run_id), do: :ok

  defp same_tree(gh, commit, head, tree, run_id) do
    case api(gh, "git/commits/#{commit}") do
      {:ok, %{"tree" => %{"sha" => ^tree}}} ->
        :ok

      {:ok, %{"tree" => %{"sha" => other}}} when is_binary(other) ->
        {:error,
         [
           "the run recorded commit #{commit} (tree #{other}), but CI run #{run_id} tested " <>
             "#{head} (tree #{tree}); they are not the same code"
         ]}

      {:ok, _commit} ->
        {:error, ["commit #{commit} names no tree"]}

      {:error, problems} ->
        {:error, problems}
    end
  end

  defp jobs(gh, run_id, page, found) do
    case api(gh, "actions/runs/#{run_id}/jobs?filter=latest&per_page=100&page=#{page}") do
      {:ok, %{"jobs" => [_ | _] = jobs, "total_count" => total}} when is_integer(total) ->
        found = found ++ jobs
        if length(found) < total, do: jobs(gh, run_id, page + 1, found), else: {:ok, found}

      {:ok, %{"jobs" => [], "total_count" => total}} when is_integer(total) ->
        {:ok, found}

      {:ok, _body} ->
        {:error, ["the jobs of CI run #{run_id} do not read"]}

      {:error, problems} ->
        {:error, problems}
    end
  end

  defp the_job(jobs, name, run_id) do
    case Enum.filter(jobs, &(is_map(&1) and &1["name"] == name)) do
      [%{"id" => id, "run_attempt" => attempt, "conclusion" => conclusion}]
      when is_integer(id) and id > 0 and is_integer(attempt) and attempt > 0 and
             is_binary(conclusion) ->
        {:ok, %{"id" => id, "run_attempt" => attempt, "conclusion" => conclusion}}

      [%{"status" => status} = job] when is_binary(status) and status != "completed" ->
        {:error,
         [
           "the CI job #{inspect(name)} (job #{inspect(job["id"])} of CI run #{run_id}) has " <>
             "not concluded: it is #{status}"
         ]}

      [_job] ->
        {:error, ["the CI job #{inspect(name)} of CI run #{run_id} does not read"]}

      [] ->
        {:error,
         [
           "CI run #{run_id} has no job named #{inspect(name)} " <>
             "(it has #{jobs |> Enum.map(&inspect(&1["name"])) |> Enum.join(", ")})"
         ]}

      [_ | _] = several ->
        {:error,
         [
           "CI run #{run_id} has #{length(several)} jobs named #{inspect(name)}; " <>
             "the journeys are walked by one job"
         ]}
    end
  end

  defp object_id(value, what) do
    if is_binary(value) and value =~ @object_id,
      do: :ok,
      else: {:error, ["#{what} is not a git object id: #{inspect(value)}"]}
  end

  defp api(gh, path) do
    with {:ok, body} <- gh.(["repos/{owner}/{repo}/" <> path]),
         {:ok, %{} = map} <- Jason.decode(body) do
      {:ok, map}
    else
      {:error, %Jason.DecodeError{}} -> {:error, ["GitHub's answer to #{path} is not JSON"]}
      {:ok, _not_an_object} -> {:error, ["GitHub's answer to #{path} is not a JSON object"]}
      {:error, reason} -> {:error, [reason]}
    end
  end

  defp gh(args) do
    case System.cmd("gh", ["api" | args], stderr_to_stdout: true) do
      {body, 0} ->
        {:ok, body}

      {out, status} ->
        {:error, "gh api #{Enum.join(args, " ")} exited #{status}: #{String.trim(out)}"}
    end
  rescue
    error in ErlangError ->
      {:error, "gh api #{Enum.join(args, " ")} could not run: #{Exception.message(error)}"}
  end

  @doc "`job` as the lock writes it."
  @spec to_json(t()) :: map()
  def to_json(%__MODULE__{} = job) do
    %{
      "run_id" => job.run_id,
      "job" => job.job,
      "job_id" => job.job_id,
      "conclusion" => job.conclusion,
      "attempt" => job.attempt,
      "tree" => job.tree
    }
  end

  @doc """
  A `AshJourneys.Json` reader for a job as `to_json/1` writes it. Every field is
  required.
  """
  @spec reader() :: (term(), String.t() -> {t() | nil, [String.t()]})
  def reader do
    Json.object(fn map, path ->
      fields = [
        run_id: Json.integer(1),
        job: Json.string(),
        job_id: Json.integer(1),
        conclusion: Json.string(),
        attempt: Json.integer(1),
        tree: Json.check(&(is_binary(&1) and &1 =~ @object_id), "a git object id")
      ]

      reads =
        Enum.map(fields, fn {key, read} ->
          {key, Json.field(map, Atom.to_string(key), path, read)}
        end)

      problems =
        Json.unknown_keys(map, Enum.map(fields, &Atom.to_string(elem(&1, 0))), path) ++
          Enum.flat_map(reads, fn {_key, {_value, problems}} -> problems end)

      if problems == [],
        do: {struct!(__MODULE__, Enum.map(reads, fn {key, {value, _}} -> {key, value} end)), []},
        else: {nil, problems}
    end)
  end
end

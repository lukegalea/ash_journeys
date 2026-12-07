defmodule AshJourneys.Criterion do
  @moduledoc """
  Journeys as acceptance evidence for a change: the journeys a goal names, and
  the journeys the change touches, each decided by whether an approved run of
  the journey proves it now. A host that checks a change against a goal (an
  agent run's done-condition, a review) calls `entries/2` and reads one verdict
  entry per journey.

  These are goal criteria that name a journey, the shape a mission's goal takes
  (an agent run's done-condition reads them). They are not the criteria an
  acceptance specification declares, which never name a journey: there, the
  plan works out which journey steps can evidence a criterion. A host passes
  this module only the criteria of a goal that names journeys.

  ## Named journeys

  A criterion that names a journey (`%{"journey" => "revoke_a_leavers_access"}`,
  string keys) is `met` when the journey's approved run proves it now in every
  locale the journey declares, or in the locales the criterion lists
  (`"locales"`). "Proves it now" is `AshJourneys.Lock.verify/6`: an approved run
  of the journey's current declaration and browser pin, whose files and lock
  entry are what approval wrote, which CI recorded, and whose text still resolves
  as it did. A journey with no approved run, or one that no longer proves it, is
  `insufficient`: it must be walked again and approved, and a person decides
  until then. A journey that is not declared is `not_met`: the criterion names
  nothing that could prove it.

  ## Touched journeys

  `touched/2` turns the journeys a change touches into criteria of their own,
  one per touched journey the goal does not already name. Which journeys a
  change touches is the caller's to compute: `entries/2` takes it as `:touched`,
  a list of journey ids or a map with a `:journeys` list of `%{id:, reasons:}`
  (the shape `AshAgentTools.JourneyImpact.touched/2` returns from the
  application's semantic manifests before and after the change; this package
  does not depend on that one).

  A touched journey, named or not, needs more than a run that still verifies:
  the approved run was walked before the change, so it says nothing about the
  code the change altered. It is `met` only when its approved run tested the
  change itself in every locale: the git tree its CI job recorded
  (`AshJourneys.CiJob`'s `tree`, in the lock entry's `ci`) equal to the `:tree`
  option. Trees, not commits, as `AshJourneys.CiJob` compares them: a squash
  merge rewrites the commit and keeps the tree, so a journey approved on the
  change's branch still proves the merged change. Otherwise it is
  `insufficient`, with the reason, until the journey is walked on the change and
  approved. With no `:tree` (a change not yet committed), or an approved run
  with no recorded CI job, a touched journey is `insufficient`: unknown never
  passes.

  ## Entries

  Each entry is `%{"id", "version", "verdict", "reasons"}` (and `"journey"`),
  the shape a criterion's verdict takes in an acceptance fold, so a host can
  return the list from its done-condition's journeys stage as it is.
  """

  alias AshJourneys.Lock

  @typedoc "A journey criterion, string keys: `\"id\"`, `\"journey\"`, optional `\"version\"`, `\"locales\"`."
  @type t :: %{String.t() => term()}

  @typedoc "A verdict entry for one journey criterion."
  @type entry :: %{String.t() => term()}

  @typedoc """
  The journeys a change touches: journey ids, or a map with a `:journeys` list
  of `%{id: id, reasons: [reason]}` (string or atom keys).
  """
  @type touched :: [String.t()] | %{required(:journeys) => [map()]} | map()

  @doc "Whether `criterion` (string keys) names a journey."
  @spec journey?(map()) :: boolean()
  def journey?(%{"journey" => journey}) when is_binary(journey) and journey != "", do: true
  def journey?(_criterion), do: false

  @doc """
  The journey criteria of `criteria` (string keys), plus one for every journey in
  `touched` that none of them names: `%{"id" => "journeys/<id>", "version" => 1,
  "journey" => id, "touched" => [reason], "wording" => ...}`. A named journey the
  change also touches keeps its own criterion, marked `"touched"`.
  """
  @spec touched(touched() | nil, [map()]) :: [t()]
  def touched(touched, criteria) do
    named = Enum.filter(criteria, &journey?/1)
    reasons = touched_reasons(touched)
    named_ids = MapSet.new(named, & &1["journey"])

    marked =
      Enum.map(named, fn c ->
        case Map.fetch(reasons, c["journey"]) do
          {:ok, why} -> Map.put(c, "touched", why)
          :error -> c
        end
      end)

    extra =
      for {id, why} <- Enum.sort(reasons), not MapSet.member?(named_ids, id) do
        %{
          "id" => "journeys/#{id}",
          "version" => 1,
          "journey" => id,
          "touched" => why,
          "wording" =>
            "The change touches journey #{id}; a run of it on the change proves it still works."
        }
      end

    marked ++ extra
  end

  @doc """
  One verdict entry per journey criterion of `criteria` and per touched journey
  (`touched/2`). Options:

    * `:root` (required) — the application's directory (where `priv/journeys` is);
    * `:touched` — the journeys the change touches (`t:touched/0`), default none;
    * `:tree` — the git tree of the change, which a touched journey's approved run must
      have tested (`git rev-parse <commit>^{tree}`);
    * `:commit` — the change's commit, used only to name it in reasons;
    * `:declared` — `{:ok, declared}` or `{:error, reasons}`, default `AshJourneys.Lock.declared/0`;
    * `:lock` — `{:ok, lock}` or `{:error, reasons}`, default `AshJourneys.Lock.read(root)`;
    * `:verify_opts` — a function of the locale giving `AshJourneys.Lock.verify/6`'s
      options (for example the `:manifest_opts` the surfaces render with), default none.

  Every criterion is decided against the same declarations and lock, read once.
  """
  @spec entries([map()], keyword()) :: [entry()]
  def entries(criteria, opts) do
    case touched(Keyword.get(opts, :touched), criteria) do
      [] ->
        []

      journeys ->
        opts = resolve(opts)
        Enum.map(journeys, &entry(&1, verdict(&1, opts)))
    end
  end

  @doc """
  The verdict of one journey criterion: `%{"verdict", "reasons"}`, and for a met
  verdict `"proven"`, one map per locale naming the run, its version, declaration
  hash, commit, tree and environment that proved it. Entries carry `"proven"` too,
  so a persisted entry can be compared against the lock as it stands later. Takes
  the options of `entries/2`.
  """
  @spec verdict(t(), keyword()) :: %{String.t() => term()}
  def verdict(%{"journey" => id} = criterion, opts) do
    opts = resolve(opts)

    with {:ok, declared} <- Keyword.fetch!(opts, :declared),
         {:ok, journey} <- fetch(declared, id),
         {:ok, lock} <- Keyword.fetch!(opts, :lock) do
      locales = criterion["locales"] || journey.ir["locales"] || []
      results = Enum.map(locales, &verify(opts[:root], lock, id, journey, &1, criterion, opts))
      fold(id, results)
    else
      {:error, :undeclared} ->
        %{"verdict" => "not_met", "reasons" => ["no journey #{id} is declared"]}

      {:error, reasons} ->
        %{"verdict" => "insufficient", "reasons" => Enum.map(List.wrap(reasons), &describe/1)}
    end
  end

  defp resolve(opts) do
    root = Keyword.fetch!(opts, :root)

    opts
    |> Keyword.put_new_lazy(:declared, &Lock.declared/0)
    |> Keyword.put_new_lazy(:lock, fn -> Lock.read(root) end)
  end

  defp fetch(declared, id) do
    case Map.fetch(declared, id) do
      {:ok, journey} -> {:ok, journey}
      :error -> {:error, :undeclared}
    end
  end

  defp verify(root, lock, id, journey, locale, criterion, opts) do
    verify_opts =
      case Keyword.get(opts, :verify_opts) do
        fun when is_function(fun, 1) -> fun.(locale)
        _ -> []
      end

    case Lock.verify(root, lock, id, journey, locale, verify_opts) do
      {:ok, entry, manifest} -> on_change(criterion, entry, manifest, locale, opts)
      {:error, refusal, reasons} -> {:error, "#{locale}: #{refusal}: #{Enum.join(reasons, "; ")}"}
    end
  end

  # A journey the change touches: only an approved run that tested the change's tree proves it.
  defp on_change(%{"touched" => _}, entry, manifest, locale, opts) do
    tree = opts[:tree]
    tested = entry |> Map.get(:ci) |> ci_tree()

    cond do
      not is_binary(tree) ->
        {:error,
         "#{locale}: touched by the change, and the change has no tree to walk it on; " <>
           "approved run #{manifest.run_id} predates it"}

      is_nil(tested) ->
        {:error,
         "#{locale}: touched by the change; approved run #{manifest.run_id} has no recorded " <>
           "CI job, so nothing says which tree it tested: walk it on the change and approve it"}

      tested == tree ->
        {:ok, "#{locale}: approved run #{manifest.run_id} tested the change's tree",
         proof(manifest, locale)}

      true ->
        {:error,
         "#{locale}: touched by the change; approved run #{manifest.run_id} tested tree " <>
           "#{short(tested)}, not the change's #{short(tree)}#{of_commit(opts[:commit])}: " <>
           "walk it on the change and approve it"}
    end
  end

  # A named journey the change does not touch: the approved run proves it.
  defp on_change(_criterion, _entry, manifest, locale, _opts),
    do: {:ok, "#{locale}: approved run #{manifest.run_id} proves it", proof(manifest, locale)}

  # What the run proved, structured: a persisted entry can be compared against the
  # lock as it stands later, instead of resting on prose in `reasons`.
  defp proof(manifest, locale) do
    %{
      "run" => manifest.run_id,
      "journey_version" => manifest.version,
      "declaration_hash" => manifest.declaration_hash,
      "commit" => manifest.commit,
      "tree" => manifest.tree && Map.get(manifest.tree, :id),
      "locale" => locale,
      "environment" => to_string(manifest.environment)
    }
  end

  defp ci_tree(%{tree: tree}) when is_binary(tree), do: tree
  defp ci_tree(_ci), do: nil

  defp of_commit(commit) when is_binary(commit), do: " (commit #{short(commit)})"
  defp of_commit(_commit), do: ""

  defp fold(id, results) do
    case for({:error, reason} <- results, do: reason) do
      [] when results != [] ->
        %{
          "verdict" => "met",
          "reasons" => for({:ok, reason, _proof} <- results, do: reason),
          "proven" => for({:ok, _reason, proof} <- results, do: proof)
        }

      [] ->
        %{"verdict" => "insufficient", "reasons" => ["journey #{id} declares no locale"]}

      reasons ->
        %{"verdict" => "insufficient", "reasons" => reasons}
    end
  end

  defp entry(criterion, verdict) do
    base = %{
      "id" => criterion["id"],
      "version" => criterion["version"],
      "journey" => criterion["journey"],
      "verdict" => verdict["verdict"],
      "reasons" => verdict["reasons"]
    }

    case verdict do
      %{"proven" => proven} -> Map.put(base, "proven", proven)
      _ -> base
    end
  end

  defp touched_reasons(nil), do: %{}

  defp touched_reasons(ids) when is_list(ids) do
    Map.new(ids, fn
      id when is_binary(id) -> {id, []}
      %{} = j -> {to_string(get(j, :id)), Enum.map(List.wrap(get(j, :reasons)), &reason/1)}
    end)
  end

  defp touched_reasons(%{} = impact), do: touched_reasons(get(impact, :journeys) || [])

  defp get(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp reason(reason) when is_binary(reason), do: reason

  defp reason(%{} = reason) do
    symbol = get(reason, :symbol)
    change = get(reason, :change)
    via = List.wrap(get(reason, :via))

    case via do
      [] -> "#{symbol} #{change}"
      via -> "#{symbol} #{change} (via #{Enum.join(via, " → ")})"
    end
  end

  defp reason(other), do: inspect(other)

  defp short(sha) when is_binary(sha), do: String.slice(sha, 0, 12)

  defp describe(reason) when is_binary(reason), do: reason
  defp describe(reason), do: inspect(reason)
end

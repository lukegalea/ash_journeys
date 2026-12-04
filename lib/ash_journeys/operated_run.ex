defmodule AshJourneys.OperatedRun do
  @moduledoc """
  An `:operated` run captured as evidence of the release it ran against, and a
  journey's verdict over such captures.

  An `:operated` run walks a journey against a deployment we operate
  (`AshJourneys.Manifest`, environment `:operated`). It records no figures and
  captures no snapshot, so `AshJourneys.RunEvidence` never counts it, and it is
  never approved into the lock: it documents nothing. What it can prove is that
  the journey works on a release, as that release runs. `capture/4` records
  exactly that, and `entry/3` turns the captures of a journey into a verdict
  entry, the shape `AshJourneys.Criterion` gives, so a mission can be checked
  against a live system and not only against a seeded world.

  ## What the host supplies

  Nothing the runner reports is taken on trust. The host supplies, from the
  deployment's own records:

    * `proof`: `[{step, correlation_id}]`, as `AshJourneys.Approval.steps_problems/4`
      takes it, and the run's `started_at` and `finished_at` set from the
      deployment's clock;
    * `release`: the release the run ran against, a map with
      * `commit`: the full SHA the release was built from;
      * `digest`: the release artifact's digest (`sha256:<hex>` or 64 hex);
      * `deploy`: the deploy record's id;
      * `deployed_at`: when that deploy went live, a UTC `DateTime`;
      * `superseded_at`: when the next deploy replaced it, a `DateTime`, or
        `nil` when the host checked that it is still the live release. The key
        must be present: a host that did not check says nothing about it;
      * `environment`: the deployment's name as the host knows it
        (`"production"`, `"staging"`, ...);
      * optionally `ci_run` and `ci_result`: the CI run that built the release
        and its result. When given, the result must be a pass.

  ## When a capture is evidence

  A capture is evidence only when none of these holds; each gives a reason, and
  all that hold are listed (`reason_codes/0`):

    * `:not_operated`: the run is not an `:operated` run;
    * `:unknown_release`: a release field is missing or malformed, or the release
      was not live for the whole run (deployed after the run started, or
      superseded before it finished);
    * `:release_failed_ci`: the CI run that built the release did not pass;
    * `:declaration_mismatch`: the run walked the journey as declared at a commit
      other than the release's (`manifest.commit` is not `release.commit`), so
      it may have walked a different journey than the release ships;
    * `:retried`, `:flaky`, `:errored`: as in `AshJourneys.RunEvidence`;
    * `:unproven`: the deployment did not prove the run
      (`AshJourneys.Approval.steps_problems/4` with the proof found problems),
      for a run that says it passed; or the journey is pending
      (`AshJourneys.Pending`), whose runs are never judged.

  A capture that is evidence has a `verdict`: `:passed` when the run passed and
  the deployment proved every step, `:failed` when the run failed on a first
  attempt. Every other capture has verdict `:unknown`. Unknown never passes.

  A capture that is not evidence is still a record, for diagnosis, with its
  reasons. `capture/4` reads nothing and writes nothing: storing it is the
  host's, as with `AshJourneys.EvidenceSink`.
  """

  alias AshJourneys.{Approval, Manifest, Pending, RunEvidence}

  @reason_codes [
    :not_operated,
    :unknown_release,
    :release_failed_ci,
    :declaration_mismatch,
    :retried,
    :flaky,
    :errored,
    :unproven
  ]

  @ci_passes ["success", "passed", "pass", :success, :passed, :pass]

  @typedoc "Why a capture is not evidence."
  @type reason_code ::
          :not_operated
          | :unknown_release
          | :release_failed_ci
          | :declaration_mismatch
          | :retried
          | :flaky
          | :errored
          | :unproven

  @typedoc "The release a run ran against (see the moduledoc)."
  @type release :: %{
          optional(:commit) => String.t(),
          optional(:digest) => String.t(),
          optional(:deploy) => String.t(),
          optional(:deployed_at) => DateTime.t(),
          optional(:superseded_at) => DateTime.t() | nil,
          optional(:environment) => String.t(),
          optional(:ci_run) => String.t() | nil,
          optional(:ci_result) => term()
        }

  @type t :: %{
          key: RunEvidence.key(),
          journey: String.t(),
          locale: String.t(),
          run_id: String.t(),
          release: release(),
          window: %{started_at: DateTime.t() | nil, finished_at: DateTime.t() | nil},
          proof: list(),
          evidence?: boolean(),
          verdict: :passed | :failed | :unknown,
          reasons: [{reason_code(), String.t()}]
        }

  @doc "The codes a capture is refused as evidence with."
  @spec reason_codes() :: [reason_code()]
  def reason_codes, do: @reason_codes

  @doc """
  Captures the `:operated` run `manifest` of the journey whose IR is `ir`, against
  `release`, proven by `proof` (see the moduledoc).
  """
  @spec capture(Manifest.t(), map(), map(), list()) :: t()
  def capture(%Manifest{} = manifest, ir, release, proof) when is_map(release) do
    release = Map.new(release, fn {k, v} -> {to_atom_key(k), v} end)

    reasons =
      case manifest.environment do
        :operated ->
          List.flatten([
            release_problems(release, manifest),
            ci(release),
            declaration(release, manifest),
            attempts(manifest),
            proven(manifest, ir, proof)
          ])

        environment ->
          [{:not_operated, "the run is a #{environment} run, not an :operated one"}]
      end

    %{
      key: RunEvidence.key(manifest),
      journey: manifest.journey,
      locale: manifest.locale,
      run_id: manifest.run_id,
      release: release,
      window: %{started_at: manifest.started_at, finished_at: manifest.finished_at},
      proof: proof,
      evidence?: reasons == [],
      verdict: verdict(reasons, manifest),
      reasons: reasons
    }
  end

  @doc """
  The verdict entry of journey `journey` over `captures` (`capture/4` results),
  in the shape `AshJourneys.Criterion` gives: `%{"id", "version", "journey",
  "verdict", "reasons"}`. `criterion` is the journey criterion (string keys,
  `"id"`, `"version"`, `"journey"`, optional `"locales"`). Options:

    * `:locales` (required unless the criterion lists them): the locales the
      journey declares;
    * `:commit`: the commit a capture's release must be of, for example the
      change's own commit. Without it, any release counts;
    * `:environments`: the deployment names a capture must be from. Without it,
      any environment counts.

  Per locale, the newest evidence capture of the journey that fits counts (by
  its run's `finished_at`). The journey is `met` when that capture passed in
  every locale; `not_met` when one failed; `insufficient` otherwise: a locale
  with no evidence capture is unknown, and unknown never passes.
  """
  @spec entry(map(), [t()], keyword()) :: %{String.t() => term()}
  def entry(%{"journey" => journey} = criterion, captures, opts \\ []) do
    locales = criterion["locales"] || Keyword.get(opts, :locales) || []

    results =
      Enum.map(locales, fn locale ->
        captures
        |> Enum.filter(&fits?(&1, journey, locale, opts))
        |> Enum.max_by(&finished_at/1, &newer?/2, fn -> nil end)
        |> locale_result(locale, journey, opts)
      end)

    %{
      "id" => criterion["id"],
      "version" => criterion["version"],
      "journey" => journey,
      "verdict" => fold(results),
      "reasons" => reasons(results, journey)
    }
  end

  defp fits?(capture, journey, locale, opts) do
    capture.evidence? and capture.journey == journey and capture.locale == locale and
      matches?(capture.release[:commit], Keyword.get(opts, :commit)) and
      in_environments?(capture.release[:environment], Keyword.get(opts, :environments))
  end

  defp matches?(_commit, nil), do: true
  defp matches?(commit, wanted), do: commit == wanted

  defp in_environments?(_environment, nil), do: true
  defp in_environments?(environment, wanted), do: environment in wanted

  defp finished_at(capture), do: capture.window.finished_at

  defp newer?(a, b), do: DateTime.compare(a, b) != :lt

  defp locale_result(nil, locale, journey, opts) do
    {:unknown,
     "#{locale}: no operated run of #{journey} is evidence" <>
       scope(Keyword.get(opts, :commit), Keyword.get(opts, :environments))}
  end

  defp locale_result(capture, locale, _journey, _opts) do
    where =
      "operated run #{capture.run_id} against release #{short(capture.release[:commit])} " <>
        "(deploy #{capture.release[:deploy]}, #{capture.release[:environment]})"

    case capture.verdict do
      :passed -> {:passed, "#{locale}: #{where} passed"}
      :failed -> {:failed, "#{locale}: #{where} failed"}
    end
  end

  defp scope(nil, nil), do: ""
  defp scope(commit, nil), do: " of release #{short(commit)}"
  defp scope(nil, envs), do: " in #{Enum.join(envs, ", ")}"
  defp scope(commit, envs), do: " of release #{short(commit)} in #{Enum.join(envs, ", ")}"

  defp fold([]), do: "insufficient"

  defp fold(results) do
    cond do
      Enum.any?(results, &match?({:failed, _}, &1)) -> "not_met"
      Enum.all?(results, &match?({:passed, _}, &1)) -> "met"
      true -> "insufficient"
    end
  end

  defp reasons([], journey), do: ["journey #{journey} names no locale to prove it in"]
  defp reasons(results, _journey), do: Enum.map(results, &elem(&1, 1))

  # A release is known only when every field is there and well formed, and it
  # was live for the whole run.
  defp release_problems(release, manifest) do
    fields =
      [
        {:commit, &Manifest.full_sha?/1, "a full commit SHA"},
        {:digest, &digest?/1, "a sha256 digest"},
        {:deploy, &present?/1, "a deploy record id"},
        {:deployed_at, &match?(%DateTime{}, &1), "a DateTime"},
        {:environment, &present?/1, "a deployment name"}
      ]
      |> Enum.flat_map(fn {key, ok?, what} ->
        if ok?.(Map.get(release, key)),
          do: [],
          else: [{:unknown_release, "the release names no #{key} (#{what})"}]
      end)

    superseded =
      case Map.fetch(release, :superseded_at) do
        :error ->
          [
            {:unknown_release,
             "the host does not say whether the release was still live (no superseded_at)"}
          ]

        {:ok, value} when is_nil(value) or is_struct(value, DateTime) ->
          []

        {:ok, other} ->
          [{:unknown_release, "the release's superseded_at is #{inspect(other)}, not a DateTime"}]
      end

    fields ++ superseded ++ live(release, manifest)
  end

  defp live(%{deployed_at: %DateTime{} = deployed} = release, %Manifest{
         started_at: %DateTime{} = started,
         finished_at: %DateTime{} = finished
       }) do
    early =
      if DateTime.compare(deployed, started) == :gt,
        do: [
          {:unknown_release,
           "the release went live at #{DateTime.to_iso8601(deployed)}, after the run started " <>
             "at #{DateTime.to_iso8601(started)}"}
        ],
        else: []

    late =
      case Map.get(release, :superseded_at) do
        %DateTime{} = superseded ->
          if DateTime.compare(superseded, finished) == :gt,
            do: [],
            else: [
              {:unknown_release,
               "the release was superseded at #{DateTime.to_iso8601(superseded)}, before the " <>
                 "run finished at #{DateTime.to_iso8601(finished)}"}
            ]

        _still_live ->
          []
      end

    early ++ late
  end

  defp live(_release, _manifest),
    do: [
      {:unknown_release,
       "the run is not dated by its deployment's clock, so the release live during it is unknown"}
    ]

  defp ci(release) do
    case {Map.get(release, :ci_run), Map.get(release, :ci_result)} do
      {nil, nil} ->
        []

      {run, result} when result in @ci_passes and is_binary(run) and run != "" ->
        []

      {nil, _result} ->
        [{:unknown_release, "the release names a CI result but no CI run"}]

      {run, result} ->
        [{:release_failed_ci, "the release's CI run #{run} did not pass (#{inspect(result)})"}]
    end
  end

  defp declaration(%{commit: commit}, %Manifest{commit: commit}), do: []

  defp declaration(release, manifest),
    do: [
      {:declaration_mismatch,
       "the run walked the journey as declared at #{short(manifest.commit)}, but the " <>
         "release is #{short(Map.get(release, :commit))}"}
    ]

  # Retried, flaky and errored, exactly as RunEvidence says them.
  defp attempts(manifest) do
    for {code, _message} = reason <- RunEvidence.classify(manifest).reasons,
        code in [:retried, :flaky, :errored],
        do: reason
  end

  # A run that says it passed must be proven by its deployment; a failed run on
  # a first attempt is its own evidence of failure.
  defp proven(%Manifest{status: :passed} = manifest, ir, proof) do
    case Approval.steps_problems(manifest, ir, :none, proof: proof) do
      [] -> []
      problems -> Enum.map(problems, &{:unproven, &1})
    end
  end

  defp proven(_manifest, ir, _proof) do
    case Pending.refusal(ir) do
      nil -> []
      reason -> [{:unproven, reason}]
    end
  end

  defp verdict([], %Manifest{status: :passed}), do: :passed
  defp verdict([], %Manifest{status: :failed}), do: :failed
  defp verdict(_reasons, _manifest), do: :unknown

  defp digest?("sha256:" <> hex), do: hex =~ ~r/\A[0-9a-f]{64}\z/
  defp digest?(hex) when is_binary(hex), do: hex =~ ~r/\A[0-9a-f]{64}\z/
  defp digest?(_value), do: false

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  defp short(commit) when is_binary(commit), do: String.slice(commit, 0, 12)
  defp short(_commit), do: "no commit"

  @release_keys ~w(commit digest deploy deployed_at superseded_at environment ci_run ci_result)

  defp to_atom_key(key) when is_atom(key), do: key
  defp to_atom_key(key) when key in @release_keys, do: String.to_existing_atom(key)
  defp to_atom_key(key), do: key
end

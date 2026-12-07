defmodule AshJourneys.RunEvidence do
  @moduledoc """
  Whether a run manifest (`AshJourneys.Manifest`) is evidence, and what each of
  its steps measured. It reads the manifest only: no file, no lock, no model.

      AshJourneys.RunEvidence.classify(manifest)
      #=> %{key: %{run_id: "ci-1", journey: "j", locale: "en", attempt: 1},
      #     evidence?: false,
      #     reasons: [{:flaky, "step(s) open took more than one attempt (flaky) ..."}],
      #     steps: [%{name: "open", class: :flaky, attempt: 2, measured: %{...}}, ...]}

  ## A run

  A run is keyed by its run id, journey, locale and attempt (`key/1`): the
  attempt is the run's `retries` plus one. A store keeps one record per key and
  refuses a second (`AshJourneys.RunStore`), so replaying or re-recording a run
  never stands in for, or refreshes, the one already kept.

  A run is evidence only when none of these holds; each gives a reason, and all
  that hold are listed:

    * `:not_captured`: it captured nothing (no `capture`), as every run before
      evidence capture, and every `:operated` run;
    * `:unknown_tree`: it does not say which tree it ran from: no `tree`, a
      commit or tree id that is not a full SHA, no word on whether the checkout
      was clean, or a `tree.commit` that is not the manifest's `commit`;
    * `:dirty_tree`: its checkout had changes;
    * `:retried`: it is not the run's first attempt (`retries` over 0);
    * `:flaky`: a step took more than one attempt, or the runner had to retry
      inside it (a navigation made again after a network error, a page
      reloaded because its app had not booted: the step's `retries`);
    * `:errored`: the run reached no verdict.

  A run that is not evidence is still kept, for diagnosis: a store records it
  marked `not evidence`, with the reasons.

  ## A step

  Each step gets a `class`:

    * `:evidence`: it passed or failed on its first attempt, with no retry
      inside it;
    * `:flaky`: it passed on a later attempt (`attempt` says which), or after
      a retry inside it (`retries` says how many). Never evidence, and it
      makes the run not evidence;
    * `:retried`: it failed on a later attempt, or after a retry inside it;
    * `:errored`: it never reached a verdict;
    * `:skipped`: an earlier step stopped the run.

  and `measured`, how a reader takes each thing the run could capture of it
  (`AshJourneys.Manifest.Measurement.presence/1`): `:absent`, `:unmeasured`,
  `:empty` or `:measured`. A thing the run did not capture is `:absent`; a
  step of a capturing run with no `snapshot` (it did not run) is `:absent` too.
  Absent, unmeasured and empty are never a pass: an observation over one is
  unknown.

  `evidence_steps/1` is the set an evidence compiler may read: the `:evidence`
  steps of a run that is evidence, and nothing else.
  """

  alias AshJourneys.Manifest
  alias AshJourneys.Manifest.{Measurement, Step}

  @typedoc "A run's key in a store."
  @type key :: %{
          run_id: String.t(),
          journey: String.t(),
          locale: String.t(),
          attempt: pos_integer()
        }

  @typedoc "Why a run is not evidence."
  @type reason_code :: :not_captured | :unknown_tree | :dirty_tree | :retried | :flaky | :errored

  @type step_class :: :evidence | :flaky | :retried | :errored | :skipped

  @type step :: %{
          name: String.t(),
          actor: String.t(),
          status: Step.status(),
          attempt: pos_integer(),
          retries: non_neg_integer(),
          class: step_class(),
          measured: %{String.t() => Measurement.presence()}
        }

  @type t :: %{
          key: key(),
          evidence?: boolean(),
          reasons: [{reason_code(), String.t()}],
          steps: [step()]
        }

  @doc "The run's key: its run id, journey, locale and attempt (`retries` + 1)."
  @spec key(Manifest.t()) :: key()
  def key(%Manifest{} = manifest) do
    %{
      run_id: manifest.run_id,
      journey: manifest.journey,
      locale: manifest.locale,
      attempt: manifest.retries + 1
    }
  end

  @doc "Classifies `manifest` (see the moduledoc)."
  @spec classify(Manifest.t()) :: t()
  def classify(%Manifest{} = manifest) do
    steps = Enum.map(manifest.steps, &step(&1, manifest.capture))

    reasons =
      [
        captured(manifest),
        tree(manifest),
        retried(manifest),
        flaky(steps),
        errored(manifest)
      ]
      |> List.flatten()

    %{key: key(manifest), evidence?: reasons == [], reasons: reasons, steps: steps}
  end

  @doc """
  The steps of `manifest` an evidence compiler may read: its `:evidence` steps
  when the run is evidence, else none.
  """
  @spec evidence_steps(Manifest.t()) :: [step()]
  def evidence_steps(%Manifest{} = manifest) do
    case classify(manifest) do
      %{evidence?: true, steps: steps} -> Enum.filter(steps, &(&1.class == :evidence))
      _not_evidence -> []
    end
  end

  defp step(%Step{} = step, capture) do
    %{
      name: step.name,
      actor: step.actor,
      status: step.status,
      attempt: step.attempts,
      retries: length(step.retries),
      class: class(step),
      measured: measured(step, capture || [])
    }
  end

  defp class(%Step{status: :skipped}), do: :skipped
  defp class(%Step{status: :errored}), do: :errored
  defp class(%Step{status: :passed, attempts: 1, retries: []}), do: :evidence
  defp class(%Step{status: :failed, attempts: 1, retries: []}), do: :evidence
  defp class(%Step{status: :passed}), do: :flaky
  defp class(%Step{status: :failed}), do: :retried

  defp measured(step, capture) do
    snapshot = step.snapshot || %{}

    values = %{
      "url" => snapshot["url"],
      "a11y" => snapshot["a11y"],
      "data_model" => snapshot["data_model"],
      "interactions" => step.interactions,
      "expectations" => step.expectations,
      "audit" => step.audit
    }

    Map.new(values, fn {kind, value} ->
      {kind, if(kind in capture, do: Measurement.presence(value), else: :absent)}
    end)
  end

  defp captured(%Manifest{capture: [_ | _]}), do: []

  defp captured(_manifest),
    do: [{:not_captured, "the run captured no evidence of its steps (no capture)"}]

  defp tree(%Manifest{tree: nil}),
    do: [{:unknown_tree, "the run does not say which tree it ran from (no tree)"}]

  defp tree(%Manifest{tree: tree, commit: commit}) do
    cond do
      not Manifest.full_sha?(tree.commit) ->
        [{:unknown_tree, "the run's tree names no full commit SHA"}]

      not Manifest.full_sha?(tree.id) ->
        [{:unknown_tree, "the run's tree names no full tree SHA"}]

      tree.commit != commit ->
        [
          {:unknown_tree,
           "the run's tree is commit #{tree.commit}, but the manifest says it ran #{commit}"}
        ]

      tree.clean == nil ->
        [{:unknown_tree, "the run does not say whether its checkout was clean"}]

      tree.clean == false ->
        [{:dirty_tree, "the run's checkout of #{tree.commit} had changes"}]

      true ->
        []
    end
  end

  defp retried(%Manifest{retries: 0}), do: []

  defp retried(%Manifest{retries: retries}),
    do: [
      {:retried,
       "the run is attempt #{retries + 1}, after #{retries} retr#{if retries == 1, do: "y", else: "ies"}; " <>
         "only a first attempt is evidence"}
    ]

  defp flaky(steps) do
    case for %{class: class} = step <- steps, class in [:flaky, :retried], do: step do
      [] ->
        []

      later ->
        [
          {:flaky,
           "step(s) " <>
             Enum.map_join(later, ", ", &later_step/1) <>
             " took more than one attempt or retried inside it (flaky); only a first " <>
             "attempt with no retry is evidence"}
        ]
    end
  end

  defp later_step(%{retries: 0} = step), do: "#{step.name} (attempt #{step.attempt})"

  defp later_step(step),
    do:
      "#{step.name} (attempt #{step.attempt}, #{step.retries} " <>
        "retr#{if step.retries == 1, do: "y", else: "ies"} inside it)"

  defp errored(%Manifest{status: :errored}),
    do: [{:errored, "the run errored, so it reached no verdict"}]

  defp errored(_manifest), do: []
end

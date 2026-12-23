defmodule AshJourneys.Test.PressJourneys do
  @moduledoc """
  Fixture: a journey that presses the acts a page pins, and one that is turned
  down at an act.
  """

  use AshJourneys.Journeys,
    surfaces: AshJourneys.Test.Surfaces,
    personas: AshJourneys.Test.Personas,
    world: AshJourneys.Test.World

  journey :decide_a_proposal do
    version 1
    kind :how_to
    title "Decide a proposal"
    goal "The reviewer approves a proposal."
    outcome "The proposal is approved."
    locales [:en]

    persona :reviewer, :member
    world bind: [proposal: {:proposal, :ready}]

    step :approve, as: :reviewer do
      open :review
      press :approve, on: :proposal
      say "Choose %{act}.", act: ui({:press, :approve})
      expect trace: [:handle_event, {:ash_action, :approve}], one_correlation: true
    end
  end

  journey :answer_a_proposal do
    version 1
    kind :how_to
    title "Answer a proposal"
    goal "The reviewer gives a verdict."
    outcome "The proposal has a verdict."
    locales [:en]

    persona :reviewer, :member
    world bind: [proposal: {:proposal, :ready}]

    step :decide, as: :reviewer do
      open :review
      press :decide, on: :proposal, confirm: true, values: [verdict: "yes"]
      figure :prompt, frame: :dialog
      say "Choose %{act}, give a verdict and confirm.", act: ui({:press, :decide})
      expect record: {:proposal, verdict: "yes"}
    end
  end

  journey :decide_your_own_proposal do
    version 1
    kind :how_to
    title "Decide your own proposal"
    goal "The proposer cannot decide their own proposal."
    outcome "The act is refused."
    locales [:en]

    persona :proposer, :member
    world bind: [proposal: {:proposal, :own}]

    step :refused, as: :proposer do
      open :review
      press :approve, on: :proposal
      say "Choose %{act}.", act: ui({:press, :approve})
      expect refused: true
    end
  end
end

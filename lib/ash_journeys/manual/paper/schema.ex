if Code.ensure_loaded?(AshPaper.Schema) do
  defmodule AshJourneys.Manual.Paper.Schema do
    @moduledoc """
    What a manual's PDF may state, read from a plain map
    (`AshJourneys.Manual.Paper.payload/3` builds it): a section per journey, with
    its title as the heading, its goal, its proof line and a table of its steps.
    A step's `what_to_do` is runs, so each `ui/1` label prints strong. Compiled
    only when ash_paper is present.

    The column labels here are placeholders: the payload carries the manual's own
    strings (`AshJourneys.Manual.strings/0`) translated for its locale. The goal
    and proof line print without a label.

    A host that renders manuals adds this module to
    `config :ash_paper, schemas: [...]`, so `mix paper.lock` locks its hash.
    """

    use AshPaper.Schema

    paper do
      key :ash_journeys_manual
      version 1

      section :journeys do
        heading [:title]
        field :goal, :text, label: "Goal"
        field :proof, :text, label: "Proof"

        table :steps do
          field :step, :text, label: "Step"
          field :who, :text, label: "Who"
          field :what_to_do, :runs, label: "What to do"
        end
      end
    end
  end
end

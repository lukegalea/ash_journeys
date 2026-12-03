defmodule AshJourneys.Dsl.Step do
  @moduledoc """
  One step of a journey, taken by one persona. `body` holds what the step does and
  checks, in order (`open`, `row_action`, `fill`, `next_step`, `back`, `submit`,
  `open_row`, `search`, `primary_action`, `reveal`, `select_card`, `tab`, `sort`,
  `page`, `figure`, `expect`); `narration` holds what
  the documentation says about it (`say`, `note`).
  """

  defstruct [:name, :as, body: [], narration: [], __spark_metadata__: nil]

  @type body ::
          AshJourneys.Dsl.Open.t()
          | AshJourneys.Dsl.RowAction.t()
          | AshJourneys.Dsl.Fill.t()
          | AshJourneys.Dsl.NextStep.t()
          | AshJourneys.Dsl.Back.t()
          | AshJourneys.Dsl.Submit.t()
          | AshJourneys.Dsl.OpenRow.t()
          | AshJourneys.Dsl.Search.t()
          | AshJourneys.Dsl.PrimaryAction.t()
          | AshJourneys.Dsl.Reveal.t()
          | AshJourneys.Dsl.SelectCard.t()
          | AshJourneys.Dsl.Tab.t()
          | AshJourneys.Dsl.Sort.t()
          | AshJourneys.Dsl.Page.t()
          | AshJourneys.Dsl.Figure.t()
          | AshJourneys.Dsl.Expect.t()

  @type t :: %__MODULE__{
          name: atom(),
          as: atom(),
          body: [body()],
          narration: [AshJourneys.Dsl.Say.t() | AshJourneys.Dsl.Note.t()]
        }

  @doc false
  # `step :name, as: :persona do … end` arrives with `as: [as: :persona]`.
  def transform(%__MODULE__{as: [as: persona]} = step), do: {:ok, %{step | as: persona}}
  def transform(step), do: {:ok, step}
end

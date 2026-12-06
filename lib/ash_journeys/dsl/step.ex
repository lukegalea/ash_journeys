defmodule AshJourneys.Dsl.Step do
  @moduledoc """
  One step of a journey, taken by one persona. `body` holds what the step does and
  checks, in order (`open`, `row_action`, `fill`, `next_step`, `back`, `submit`,
  `open_row`, `search`, `primary_action`, `reveal`, `select_card`, `tab`, `sort`,
  `page`, `click`, `select`, `await`, `figure`, `expect`); `narration` holds what
  the documentation says about it (`say`, `note`).

  `in` is the app the step walks, as written (`step :edit, as: :admin, in:
  :second`); `app` is that app when it is not the module's default app, and `nil`
  when it is.
  """

  defstruct [:name, :as, :in, :app, body: [], narration: [], __spark_metadata__: nil]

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
          | AshJourneys.Dsl.Click.t()
          | AshJourneys.Dsl.Select.t()
          | AshJourneys.Dsl.Await.t()
          | AshJourneys.Dsl.Figure.t()
          | AshJourneys.Dsl.Expect.t()

  @type t :: %__MODULE__{
          name: atom(),
          as: atom(),
          in: atom() | nil,
          app: atom() | nil,
          body: [body()],
          narration: [AshJourneys.Dsl.Say.t() | AshJourneys.Dsl.Note.t()]
        }

  @doc false
  # `step :name, as: :persona do … end` arrives with `as: [as: :persona]`, and
  # `step :name, as: :persona, in: :app do … end` with `as: [as: :persona, in: :app]`.
  def transform(%__MODULE__{as: opts} = step) when is_list(opts) do
    case Keyword.split(opts, [:as, :in]) do
      {taken, []} ->
        persona = Keyword.get(taken, :as)
        app = Keyword.get(taken, :in, step.in)

        cond do
          not (is_atom(persona) and persona != nil) ->
            {:error, "step #{inspect(step.name)} needs `as:`, the persona taking it"}

          not is_atom(app) ->
            {:error, "step #{inspect(step.name)}: `in:` names an app, got #{inspect(app)}"}

          true ->
            {:ok, %{step | as: persona, in: app}}
        end

      {_taken, unknown} ->
        {:error,
         "step #{inspect(step.name)} takes `as:` and `in:`, got #{inspect(Keyword.keys(unknown))}"}
    end
  end

  def transform(step), do: {:ok, step}
end

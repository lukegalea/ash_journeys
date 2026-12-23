defmodule AshJourneys.Dsl.Press do
  @moduledoc """
  Presses an act a page pins (an `act` of an `AshA2ui` surface's `pinned_acts`), by
  its name in the surface's manifest. `on` names the world binding whose record the
  act runs on, when that is not the record the page is about. `confirm: true`
  declares that the act asks for confirmation and the journey confirms it, and
  `values` gives the prompt the act opens, by field name.
  """

  defstruct [:act, :on, confirm: false, values: [], __spark_metadata__: nil]

  @type t :: %__MODULE__{
          act: String.t(),
          on: atom() | nil,
          confirm: boolean(),
          values: keyword()
        }
end

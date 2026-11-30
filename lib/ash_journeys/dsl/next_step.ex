defmodule AshJourneys.Dsl.NextStep do
  @moduledoc "Moves a stepped form, by its A2UI manifest id, on to its next step."

  defstruct [:form, __spark_metadata__: nil]

  @type t :: %__MODULE__{form: String.t()}
end

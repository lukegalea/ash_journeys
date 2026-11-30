defmodule AshJourneys.Dsl.Back do
  @moduledoc "Moves a stepped form, by its A2UI manifest id, back to its previous step."

  defstruct [:form, __spark_metadata__: nil]

  @type t :: %__MODULE__{form: String.t()}
end

defmodule AshJourneys.Manual.Dsl.Persona do
  @moduledoc "How a manual calls a persona its journeys name: a persona name and a label msgid."

  defstruct [:name, :label, __spark_metadata__: nil]

  @type t :: %__MODULE__{name: atom(), label: String.t()}
end

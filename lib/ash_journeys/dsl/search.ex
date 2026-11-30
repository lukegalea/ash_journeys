defmodule AshJourneys.Dsl.Search do
  @moduledoc "Types text into a table's search box, by the table's A2UI manifest id."

  defstruct [:table, :text, __spark_metadata__: nil]

  @type t :: %__MODULE__{table: String.t(), text: String.t()}
end

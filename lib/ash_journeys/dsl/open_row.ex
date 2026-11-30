defmodule AshJourneys.Dsl.OpenRow do
  @moduledoc """
  Opens the row of a bound record in a table, by the table's A2UI manifest id: the
  table's primary action where the catalog draws one, else the row's select.
  """

  defstruct [:table, :on, __spark_metadata__: nil]

  @type t :: %__MODULE__{table: String.t(), on: atom()}
end

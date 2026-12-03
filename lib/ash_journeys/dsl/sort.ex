defmodule AshJourneys.Dsl.Sort do
  @moduledoc """
  Sorts a table by a header until it sorts in `direction`: the anchor is a
  `:sort` anchor of the surface's `AshA2ui.Manifest` (`"<table>.sort.<column>"`).
  """

  defstruct [:anchor, :direction, __spark_metadata__: nil]

  @type t :: %__MODULE__{anchor: String.t(), direction: :asc | :desc}
end

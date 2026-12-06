defmodule AshJourneys.Dsl.Tab do
  @moduledoc """
  Selects a tab the page draws for one of a table's presets: the anchor is a
  `:tab` anchor of the surface's `AshA2ui.Manifest` (`"<table>.tab.<preset>"`).
  """

  defstruct [:anchor, __spark_metadata__: nil]

  @type t :: %__MODULE__{anchor: String.t()}
end

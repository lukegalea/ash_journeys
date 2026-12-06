defmodule AshJourneys.Dsl.SelectCard do
  @moduledoc """
  Selects a summary card the page draws over a table: the anchor is a `:card`
  anchor of the surface's `AshA2ui.Manifest` (`"<table>.card.<card>"`).
  """

  defstruct [:anchor, __spark_metadata__: nil]

  @type t :: %__MODULE__{anchor: String.t()}
end

defmodule AshJourneys.Dsl.Page do
  @moduledoc """
  Turns a table's page, to the `:next` or the `:previous` one: the anchor is a
  `:page` anchor of the surface's `AshA2ui.Manifest` (`"<table>.page"`).
  """

  defstruct [:anchor, :to, __spark_metadata__: nil]

  @type t :: %__MODULE__{anchor: String.t(), to: :next | :previous}
end

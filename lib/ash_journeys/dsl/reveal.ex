defmodule AshJourneys.Dsl.Reveal do
  @moduledoc """
  Reveals the values behind a "+N more" tag on the row of a bound record: the
  anchor is a `:reveal` anchor of the surface's `AshA2ui.Manifest`
  (`"<table>.reveal.<column>"`).
  """

  defstruct [:anchor, :on, __spark_metadata__: nil]

  @type t :: %__MODULE__{anchor: String.t(), on: atom()}
end

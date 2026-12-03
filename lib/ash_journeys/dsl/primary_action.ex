defmodule AshJourneys.Dsl.PrimaryAction do
  @moduledoc """
  Clicks the primary action on the row of a bound record: the anchor is a
  `:primary_action` anchor of the `AshA2ui.Manifest` of the surface the persona is
  on (`"<table>.primary_action"`).
  """

  defstruct [:anchor, :on, __spark_metadata__: nil]

  @type t :: %__MODULE__{anchor: String.t(), on: atom()}
end

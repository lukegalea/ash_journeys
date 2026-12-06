defmodule AshJourneys.Dsl.Click do
  @moduledoc """
  Clicks an anchor of an app's DOM manifest (`AshJourneys.Anchors.Dom`), by its
  id, on the surface the persona is on.
  """

  defstruct [:anchor, __spark_metadata__: nil]

  @type t :: %__MODULE__{anchor: String.t()}
end

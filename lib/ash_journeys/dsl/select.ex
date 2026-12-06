defmodule AshJourneys.Dsl.Select do
  @moduledoc """
  Chooses an option of a select an app's DOM manifest declares
  (`AshJourneys.Anchors.Dom`), by the anchor's id and the option's value or
  label.
  """

  defstruct [:anchor, :option, __spark_metadata__: nil]

  @type t :: %__MODULE__{anchor: String.t(), option: String.t()}
end

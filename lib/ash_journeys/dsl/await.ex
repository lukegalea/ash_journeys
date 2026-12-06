defmodule AshJourneys.Dsl.Await do
  @moduledoc """
  Waits, at most `within` milliseconds, until the host's `AshJourneys.Probe` says
  the record bound to `binding` is visible as `kind` to the app the step walks.
  The wait is measured; running out of time errors the step, saying where the
  record stalled. It never passes on a timeout.
  """

  defstruct [:visible, :within, __spark_metadata__: nil]

  @type t :: %__MODULE__{visible: {kind :: atom(), binding :: atom()}, within: pos_integer()}
end

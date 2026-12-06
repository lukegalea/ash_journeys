defmodule AshJourneys.Dsl.Open do
  @moduledoc """
  Opens a surface, by its id in the app's surface registry. `bindings` name the
  bound records its address takes (`open :item, item: :item`), for a runner that
  builds the surface's URL from them.
  """

  defstruct [:surface, bindings: [], __spark_metadata__: nil]

  @type t :: %__MODULE__{surface: atom(), bindings: keyword(atom())}
end

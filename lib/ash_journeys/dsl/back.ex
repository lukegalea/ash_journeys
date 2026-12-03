defmodule AshJourneys.Dsl.Back do
  @moduledoc """
  Goes back. With a `form`, moves a stepped form, by its A2UI manifest id, back
  to its previous step. With `to` and `anchor`, goes back in the browser's
  history to surface `to`, whose table the `:history` anchor names
  (`"<table>.history"`) has its query state restored.
  """

  defstruct [:form, :to, :anchor, __spark_metadata__: nil]

  @type t :: %__MODULE__{form: String.t() | nil, to: atom() | nil, anchor: String.t() | nil}
end

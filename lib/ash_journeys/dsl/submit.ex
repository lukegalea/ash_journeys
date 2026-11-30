defmodule AshJourneys.Dsl.Submit do
  @moduledoc """
  Submits a form, by its A2UI manifest id. `as` binds the record the form created or
  updated, for later steps to name like a world binding.
  """

  defstruct [:form, :as, __spark_metadata__: nil]

  @type t :: %__MODULE__{form: String.t(), as: atom() | nil}
end

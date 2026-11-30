defmodule AshJourneys.Dsl.Fill do
  @moduledoc """
  Fills fields of a form, by its A2UI manifest id (`"form.create"` or
  `"form.update"`), on the surface the persona is on. Each value is cast against
  the input of the form's Ash action it fills when the journey compiles.
  """

  defstruct [:form, values: [], __spark_metadata__: nil]

  @type t :: %__MODULE__{form: String.t(), values: keyword()}
end

defmodule AshJourneys.Dsl.Expect do
  @moduledoc """
  What a step must have caused: a trace chain (optionally under one correlation id,
  with the audit rows it wrote), a record's attributes, the surface a persona lands
  on, or what the page shows: sections, and fields of a form or a section.
  """

  defstruct [
    :record,
    :lands_on,
    trace: [],
    shows: [],
    one_correlation: false,
    audit: false,
    __spark_metadata__: nil
  ]

  @type trace_entry :: atom() | {:ash_action, atom()}

  @type shown :: {:section, String.t()} | {:field, String.t(), atom()}

  @type t :: %__MODULE__{
          trace: [trace_entry()],
          shows: [shown()],
          one_correlation: boolean(),
          audit: boolean(),
          record: {atom(), keyword()} | nil,
          lands_on: atom() | nil
        }
end

defmodule AshJourneys.Dsl.Expect do
  @moduledoc """
  What a step must have caused: a trace chain (optionally under one correlation id,
  with the audit rows it wrote), a record's attributes, the surface a persona lands
  on, what the page shows (sections, and fields of a form or a section), or that the
  process instance of a bound record waits at, or has completed, a user task.

  On an app addressed by a DOM manifest (`AshJourneys.Anchors.Dom`), `text` names
  anchors and the text each shows, and `row` the row of a bound record an anchor
  names. `request` names the requests the step must have made, on any app.
  """

  defstruct [
    :record,
    :lands_on,
    :task,
    :subject,
    :row,
    trace: [],
    text: [],
    request: [],
    shows: [],
    one_correlation: false,
    audit: false,
    refused: false,
    __spark_metadata__: nil
  ]

  @type trace_entry :: atom() | {:ash_action, atom()}

  @type shown :: {:section, String.t()} | {:field, String.t(), atom()}

  @type task :: {process :: String.t(), task :: String.t(), :waiting | :completed}

  @type request ::
          {:graphql, operation :: String.t(), :query | :mutation | :subscription}
          | {:http, method :: atom(), route :: String.t()}

  @type t :: %__MODULE__{
          trace: [trace_entry()],
          shows: [shown()],
          one_correlation: boolean(),
          audit: boolean(),
          refused: boolean(),
          record: {atom(), keyword()} | nil,
          lands_on: atom() | nil,
          task: task() | nil,
          subject: atom() | nil,
          text: [{anchor :: String.t(), text :: String.t()}],
          row: {anchor :: String.t(), keyword()} | nil,
          request: [request()]
        }
end

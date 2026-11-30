defmodule AshJourneys.ProcessRegistry do
  @moduledoc """
  The host's registry of BPMN processes, as journeys see it. A journey that expects
  a process to wait at, or have completed, a user task (`expect task:`) names the
  process by the key the host knows it by, and verification asks this registry for
  that process's BPMN XML. ash_bpmn compiles it (`AshBpmn.Compiler`), and the
  verifier checks the task is one of its user tasks.

  It is called when journey modules are verified, after compilation, so it may read
  the host's files or compiled modules freely.
  """

  @doc "The BPMN XML of the process with `key`, or `nil` when the host has none."
  @callback process(key :: String.t()) :: String.t() | nil
end

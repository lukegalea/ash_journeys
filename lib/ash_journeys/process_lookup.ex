defmodule AshJourneys.ProcessLookup do
  @moduledoc false
  # BPMN processes from the host's `AshJourneys.ProcessRegistry`, compiled by ash_bpmn,
  # for the verifiers. ash_bpmn is optional: without it, no process task can be named.

  @compile {:no_warn_undefined, AshBpmn.Compiler}

  @doc """
  `:ok` when `task` is a user task of the process `process` that `registry` gives,
  else an error saying why. A registry that is not a `AshJourneys.ProcessRegistry`
  is `AshJourneys.Verifiers.VerifyHosts`' error to report, so it gives `:ok` here.
  """
  @spec user_task(module() | nil, String.t(), String.t()) :: :ok | {:error, String.t()}
  def user_task(registry, process, task) do
    with :ok <- loaded(),
         :ok <- registry(registry),
         {:ok, xml} <- xml(registry, process),
         {:ok, graph} <- compile(process, xml) do
      user_tasks = for {id, %{"type" => "userTask"}} <- graph["nodes"], do: id

      case graph["nodes"][task] do
        %{"type" => "userTask"} ->
          :ok

        nil ->
          {:error,
           "process #{inspect(process)} has no task #{inspect(task)} " <>
             "(its user tasks are #{inspect(Enum.sort(user_tasks))})"}

        %{"type" => type} ->
          {:error,
           "task #{inspect(task)} of process #{inspect(process)} is a #{type}, not a user " <>
             "task; a journey waits at or completes only a user task " <>
             "(its user tasks are #{inspect(Enum.sort(user_tasks))})"}
      end
    else
      :skip -> :ok
      {:error, message} -> {:error, message}
    end
  end

  defp loaded do
    if Code.ensure_loaded?(AshBpmn.Compiler),
      do: :ok,
      else:
        {:error,
         "naming a process task needs the ash_bpmn dependency, which is not loaded; " <>
           "add ash_bpmn to the host's dependencies"}
  end

  defp registry(nil),
    do:
      {:error,
       "naming a process task needs a process registry; give `use AshJourneys.Journeys` " <>
         "a `processes:` module implementing AshJourneys.ProcessRegistry"}

  defp registry(registry) do
    if Code.ensure_loaded?(registry) and function_exported?(registry, :process, 1),
      do: :ok,
      else: :skip
  end

  defp xml(registry, process) do
    case registry.process(process) do
      xml when is_binary(xml) -> {:ok, xml}
      nil -> {:error, "#{inspect(process)} is not a process in #{inspect(registry)}"}
    end
  end

  defp compile(process, xml) do
    case AshBpmn.Compiler.compile(xml) do
      {:ok, graph} ->
        {:ok, graph}

      {:error, errors} ->
        {:error,
         "process #{inspect(process)} does not compile: " <>
           Enum.map_join(errors, "; ", &"#{&1.path}: #{&1.message}")}
    end
  end
end

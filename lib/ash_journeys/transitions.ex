defmodule AshJourneys.Transitions do
  @moduledoc false
  # The state-machine transitions an Ash action takes, for the start-of-run check and
  # the index. ash_state_machine is optional: without it no resource is a state
  # machine, so no action is a transition.

  @compile {:no_warn_undefined, AshStateMachine.Info}

  @typedoc "One edge a transition action may take: from one state to another."
  @type edge :: %{resource: module(), action: atom(), from: atom(), to: atom()}

  @doc "Whether `resource` is a state machine (`AshStateMachine`)."
  @spec state_machine?(module()) :: boolean()
  def state_machine?(resource) do
    Code.ensure_loaded?(AshStateMachine.Info) and
      AshStateMachine in Ash.Resource.Info.extensions(resource)
  end

  @doc """
  The transitions `action` of `resource` is declared to take, each with the states
  it leaves and those it enters, wildcards expanded; `[]` when it is no transition.
  """
  @spec transitions(module(), atom()) :: [%{from: [atom()], to: [atom()]}]
  def transitions(resource, action) do
    if state_machine?(resource) do
      all = AshStateMachine.Info.state_machine_all_states(resource)

      for transition <- AshStateMachine.Info.state_machine_transitions(resource, action) do
        %{from: expand(transition.from, all), to: expand(transition.to, all)}
      end
    else
      []
    end
  end

  @doc "Each `{from, to}` edge `action` of `resource` may take, once each."
  @spec edges(module(), atom()) :: [edge()]
  def edges(resource, action) do
    for %{from: from, to: to} <- transitions(resource, action),
        from <- from,
        to <- to,
        uniq: true,
        do: %{resource: resource, action: action, from: from, to: to}
  end

  @doc """
  The state `record` is in, as one of the state machine's states, or an error
  naming what is missing.
  """
  @spec state(module(), term()) :: {:ok, atom()} | {:error, String.t()}
  def state(resource, record) when is_map(record) do
    attribute = AshStateMachine.Info.state_machine_state_attribute!(resource)

    case Map.get(record, attribute) do
      nil ->
        {:error, "its record has no #{inspect(attribute)}"}

      value ->
        all = AshStateMachine.Info.state_machine_all_states(resource)
        {:ok, Enum.find(all, value, &(to_string(&1) == to_string(value)))}
    end
  end

  def state(_resource, record), do: {:error, "its value #{inspect(record)} is not a record"}

  @doc "The states a record of `resource` is created in."
  @spec initial_states(module()) :: [atom()]
  def initial_states(resource),
    do: AshStateMachine.Info.state_machine_initial_states!(resource)

  defp expand(states, all) do
    states = List.wrap(states)
    if :* in states, do: all, else: states
  end
end

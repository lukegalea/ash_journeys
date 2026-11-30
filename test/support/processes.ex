defmodule AshJourneys.Test.Processes do
  @moduledoc false
  @behaviour AshJourneys.ProcessRegistry

  @processes %{"accounts.close" => "test/fixtures/processes/close_account.bpmn"}

  for {_key, path} <- @processes, do: @external_resource(path)

  @impl true
  def process(key) do
    case Map.fetch(@processes, key) do
      {:ok, path} -> File.read!(path)
      :error -> nil
    end
  end
end

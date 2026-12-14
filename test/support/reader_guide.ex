defmodule AshJourneys.Test.ReaderGuide do
  @moduledoc """
  Fixture: the guide fragment on a resource whose policy lets a reader see only the
  guides whose ids the actor names (`%{guides: [...]}`).
  """

  use Ash.Resource,
    domain: AshJourneys.Test.Domain,
    data_layer: Ash.DataLayer.Simple,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [AshJourneys.JourneyGuide]

  policies do
    policy action_type(:read) do
      authorize_if expr(id in ^actor(:guides))
    end
  end
end

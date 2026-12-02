defmodule AshJourneys.Persona do
  @moduledoc """
  The host's personas: who a journey's `persona :name, :role` signs in as.

  A runner (`ash_browser_tests`) calls it once per persona, after the world is
  seeded, and signs a browser context in as the actor it returns. This package only
  declares the contract.

  ## The declared roles (optional)

  `roles/0` lists the host roles a persona can sign in as. Journeys do not read
  it. It is for packages that verify other declarations against the same
  personas, such as an acceptance criterion naming the role it is taken as. A
  host that does not implement it has no declared list, and such a package must
  refuse a role it cannot check rather than accept it.
  """

  @doc """
  The actor persona `name` with host role `role` signs in as, in a seeded world.
  `bindings` are the world's bound records, by binding name (`AshJourneys.World`).
  """
  @callback actor(role :: atom(), name :: atom(), bindings :: %{atom() => term()}) ::
              {:ok, actor :: term()} | {:error, term()}

  @doc "The host roles a persona can sign in as. Optional: see \"The declared roles\" above."
  @callback roles() :: [atom()]

  @optional_callbacks roles: 0
end

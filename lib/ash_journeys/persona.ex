defmodule AshJourneys.Persona do
  @moduledoc """
  The host's personas: who a journey's `persona :name, :role` signs in as.

  A runner (`ash_browser_tests`) calls it once per persona, after the world is
  seeded, and signs a browser context in as the actor it returns. This package only
  declares the contract.

  ## The declared roles (optional)

  ## Signing in to each app (optional)

  A journey module may walk more than one app (`use AshJourneys.Journeys,
  apps: …`). A runner keeps one browser context per persona across every app, and
  calls `sign_in/3` once per app the persona's steps walk, after `actor/3`. It
  puts what that app needs to see the persona as signed in (a session cookie, a
  token in storage) into the persona's context. The accounts it signs in to are
  the host's to provision once, with the seeded world, not per run.

  A host that does not implement it signs every persona in to the default app as
  its runner always has.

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

  @doc """
  Signs `persona` in to `app` within the runner's browser session `session`, and
  returns what the runner continues with. `persona` is `%{name:, role:, actor:,
  bindings:, locale:}`. What `session` is (a test connection, a browser context)
  is the runner's. Optional: see "Signing in to each app" above.
  """
  @callback sign_in(session :: term(), persona :: map(), app :: atom()) ::
              {:ok, session :: term()} | {:error, term()}

  @optional_callbacks roles: 0, sign_in: 3
end

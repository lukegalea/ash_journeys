defmodule AshJourneys.Test.ProcessJourneys do
  @moduledoc """
  Fixture: a journey that walks state-machine transitions, by a row action and by
  an edit form's submit, and expects a process to wait at a user task and then to
  have completed it.
  """

  use AshJourneys.Journeys,
    surfaces: AshJourneys.Test.Surfaces,
    personas: AshJourneys.Test.Personas,
    world: AshJourneys.Test.World,
    processes: AshJourneys.Test.Processes

  journey :close_an_account do
    version 1
    kind :how_to
    title "Close an account"
    goal "The account is closed and its review done."
    outcome "The account is closed."
    locales [:en]

    persona :admin, :tenant_admin
    world packs: [:accounts], bind: [account: {:account, "acme"}]

    step :suspend, as: :admin do
      open :accounts
      row_action "accounts.suspend", on: :account

      say "Open %{surface} and choose %{action}.",
        surface: ui(:accounts),
        action: ui({:row_action, "accounts.suspend"})

      expect task: {"accounts.close", "Review", :waiting}, subject: :account
    end

    step :close, as: :admin do
      open_row "accounts", on: :account
      fill "form.update", reason: "A duplicate"
      submit "form.update"
      say "Give the reason and save."
      expect trace: [{:ash_action, :close}]
      expect task: {"accounts.close", "Review", :completed}, subject: :account
    end
  end
end

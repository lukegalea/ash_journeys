defmodule AshJourneys.Test.PurposeJourneys do
  @moduledoc "Fixture: journeys whose purposes are not the default."

  use AshJourneys.Journeys,
    surfaces: AshJourneys.Test.Surfaces,
    personas: AshJourneys.Test.Personas,
    world: AshJourneys.Test.World,
    gettext: AshJourneys.Test.Gettext

  # Not a documentation journey: no kind, and no narration.
  journey :check_a_removal do
    version 1
    purpose [:regression, :acceptance]
    title "Check a removal"
    goal "They are gone."
    outcome "They no longer appear."
    locales [:en]

    persona :admin, :tenant_admin
    world bind: [leaver: {:user, :leaver}]

    step :remove, as: :admin do
      open :people
      row_action "people.remove", on: :leaver, confirm: true
      figure :confirm, frame: :dialog
      expect trace: [:handle_event, {:ash_action, :remove}]
    end
  end

  # Every purpose: a documentation journey, published as one. The same steps as
  # `AshJourneys.Test.Offboarding`'s `:remove_a_person`.
  journey :remove_a_person_for_every_purpose do
    version 1
    purpose [:docs, :acceptance, :regression]
    kind :tutorial
    title "Remove a person"
    goal "They are gone."
    outcome "They no longer appear."
    locales [:en]

    persona :admin, :tenant_admin
    world bind: [leaver: {:user, :leaver}]

    step :remove, as: :admin do
      open :people
      row_action "people.remove", on: :leaver, confirm: true
      figure :confirm, frame: :dialog
      say "Choose %{action} and confirm.", action: ui({:row_action, "people.remove"})
      expect trace: [:handle_event, {:ash_action, :remove}]
    end
  end
end

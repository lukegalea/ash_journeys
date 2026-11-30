defmodule AshJourneys.Test.TeamJourneys do
  @moduledoc """
  Fixture: a journey that uses every step that fills, walks and submits a form,
  opens and searches rows, and checks what a page shows, and every `ui/1` label
  and figure frame they add.
  """

  use AshJourneys.Journeys,
    surfaces: AshJourneys.Test.Surfaces,
    personas: AshJourneys.Test.Personas,
    world: AshJourneys.Test.World,
    gettext: AshJourneys.Test.Gettext

  journey :create_and_rename_a_team do
    version 1
    kind :how_to
    title "Create and rename a team"
    goal "The team exists under its new name."
    outcome "The team has its new name."
    locales [:en, :fr]

    persona :admin, :tenant_admin
    world packs: [:teams]

    step :create, as: :admin do
      open :teams
      fill "form.create", name: "Platform", code: "PLT"

      say "Open %{surface} and fill in %{name} on the %{step} step.",
        surface: ui(:teams),
        name: ui({:field, "form.create", :name}),
        step: ui({:step, "form.create", "basics"})

      figure :basics, frame: {:form, "form.create"}
      next_step "form.create"
      fill "form.create", size: 4
      back "form.create"
      next_step "form.create"
      submit "form.create", as: :team
      expect trace: [{:ash_action, :create}]
    end

    step :find, as: :admin do
      search "teams", "Plat"
      open_row "teams", on: :team

      say "Find it in %{section} and choose %{open}.",
        section: ui({:section, "all"}),
        open: ui({:primary_action, "teams"})

      expect shows: [{:section, "all"}, {:field, "all", :name}]
      figure :found, frame: {:section, "all"}
    end

    step :rename, as: :admin do
      fill "form.update", name: "Core platform"
      next_step "form.update"
      submit "form.update"
      say "Change %{name} and save.", name: ui({:field, "form.update", :name})
      expect shows: [{:field, "form.update", :name}], record: {:team, name: "Core platform"}
    end
  end
end

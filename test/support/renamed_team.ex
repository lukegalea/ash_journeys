defmodule AshJourneys.Test.RenamedTeam do
  @moduledoc """
  Fixture: `AshJourneys.Test.Team`'s surface after a rename: the same forms, table
  and section, with the name field labelled "Team name". A journey approved
  against `Team` resolves other text on it.
  """

  use AshA2ui.Standalone

  a2ui do
    for_resource AshJourneys.Test.Team
    surface_id "teams"
    title "Teams"

    query :teams_query do
      search_fields [:name]
    end

    section_nav do
      nav_item :teams, label: "All teams", anchor: "all"
    end

    component :table, :teams do
      section "All teams"
      fields [:name, :code, :size]
      query :teams_query

      primary_action do
        labels []
      end
    end

    component :form do
      fields [:name, :code, :size, :lead]
      create_action :create
      update_action :update

      step :basics do
        label "Basics"
        fields [:name, :code]
      end

      step :details do
        label "Details"
        fields [:size, :lead]
      end
    end

    field :name do
      label "Team name"
    end
  end
end

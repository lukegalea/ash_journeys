defmodule AshJourneys.Test.Team do
  @moduledoc """
  Fixture: teams, created and edited through a stepped form (`:basics`, then
  `:details`), listed on a searchable table with a primary row action, under a
  section a section nav reaches. `name` is the one field a create must fill;
  `size` has a default.
  """

  use Ash.Resource,
    domain: AshJourneys.Test.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshA2ui]

  ets do
    private? true
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true, allow_nil?: false
    attribute :code, :string, public?: true
    attribute :size, :integer, public?: true, default: 1, constraints: [min: 1]
    attribute :lead, :string, public?: true
  end

  actions do
    defaults [:read]

    create :create do
      primary? true
      accept [:name, :code, :size, :lead]
    end

    update :update do
      primary? true
      accept [:name, :code, :size, :lead]
    end
  end

  a2ui do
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
      label "Name"
    end
  end
end

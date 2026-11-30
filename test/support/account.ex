defmodule AshJourneys.Test.Account do
  @moduledoc """
  Fixture: accounts with a state machine. An account is created `:open`; the
  `:suspend` and `:reopen` row actions move it between `:open` and `:suspended`,
  and the edit form's `:close` action closes it from either.
  """

  use Ash.Resource,
    domain: AshJourneys.Test.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshA2ui, AshStateMachine]

  ets do
    private? true
  end

  state_machine do
    initial_states([:open])
    default_initial_state(:open)

    transitions do
      transition(:suspend, from: :open, to: :suspended)
      transition(:reopen, from: :suspended, to: :open)
      transition(:close, from: [:open, :suspended], to: :closed)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true, allow_nil?: false
    attribute :reason, :string, public?: true
  end

  actions do
    defaults [:read]

    create :create do
      primary? true
      accept [:name, :reason]
    end

    update :suspend do
      accept []
      change transition_state(:suspended)
    end

    update :reopen do
      accept []
      change transition_state(:open)
    end

    update :close do
      accept [:name, :reason]
      change transition_state(:closed)
    end
  end

  a2ui do
    surface_id "accounts"
    title "Accounts"

    component :table, :accounts do
      fields [:name, :state]
      row_actions [:suspend, :reopen]
    end

    component :form do
      fields [:name, :reason]
      create_action :create
      update_action :close
    end
  end
end

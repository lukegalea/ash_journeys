defmodule AshJourneys.Test.Proposal do
  @moduledoc """
  Fixture: a proposal that is decided once. A proposal is created `:proposed`; the
  `:approve` and `:decide` actions each close it, `:decide` with a verdict.
  """

  use Ash.Resource,
    domain: AshJourneys.Test.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshStateMachine]

  ets do
    private? true
  end

  state_machine do
    initial_states([:proposed])
    default_initial_state(:proposed)

    transitions do
      transition(:approve, from: :proposed, to: :approved)
      transition(:decide, from: :proposed, to: :decided)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true, allow_nil?: false
    attribute :verdict, :string, public?: true
  end

  actions do
    defaults [:read]

    create :create do
      primary? true
      accept [:name]
    end

    update :approve do
      require_atomic? false
      change transition_state(:approved)
    end

    update :decide do
      require_atomic? false
      argument :verdict, :string, allow_nil?: false, constraints: [min_length: 2]
      argument :note, :string
      argument :due, :date
      change set_attribute(:verdict, arg(:verdict))
      change transition_state(:decided)
    end
  end
end

defmodule AshJourneys.Test.ReviewUI do
  @moduledoc """
  Fixture surface: the page of one proposal, with the acts it pins. `:approve` acts
  at once, `:decide` asks for a verdict first, `:page` is a link.
  """

  use AshA2ui.Standalone

  a2ui do
    for_resource AshJourneys.Test.Proposal
    surface_id "review"
    title "Review"

    context :proposal do
      resource AshJourneys.Test.Proposal
      option_label :name
      picker false
    end

    pinned_acts do
      context :proposal
      label :name

      act :approve do
        run :approve
        variant :primary
      end

      act :decide do
        run :decide
      end

      act :page do
        label "Its page"
        href :name
      end
    end

    component :detail, :facts do
      context :proposal
      fields [:name]
    end

    action :decide do
      prompt_fields [:verdict, :note, :due]
    end
  end
end

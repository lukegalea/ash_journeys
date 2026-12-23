defmodule AshJourneys.Test.Domain do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource AshJourneys.Test.Member
    resource AshJourneys.Test.RenamedMember
    resource AshJourneys.Test.Team
    resource AshJourneys.Test.Account
    resource AshJourneys.Test.Asset
    resource AshJourneys.Test.Proposal

    resource AshJourneys.Test.JourneyGuide do
      define :guides, action: :read, args: [:locale]
      define :guides_for_surface, action: :for_surface, args: [:surface, :locale]
      define :guide, action: :get, args: [:id, :locale]
    end

    resource AshJourneys.Test.ReaderGuide do
      define :reader_guides, action: :read, args: [:locale]
      define :reader_guides_for_surface, action: :for_surface, args: [:surface, :locale]
      define :reader_guide, action: :get, args: [:id, :locale]
    end
  end
end

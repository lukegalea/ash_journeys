defmodule AshJourneys.Test.Manuals do
  @moduledoc "Fixture: a manual of two journeys, in English and French, translated."

  use AshJourneys.Manual

  manual :administrators do
    title "Administering people and teams"
    journeys [:revoke_a_leavers_access, :create_and_rename_a_team]
    locales [:en, :fr]
    persona :admin, "Administrator"
    persona :leaver, "The person leaving"
  end
end

defmodule AshJourneys.Test.UntranslatedManual do
  @moduledoc "Fixture: a manual whose title nobody translated into French."

  use AshJourneys.Manual

  manual :teams do
    title "A guide nobody translated"
    journeys [:create_and_rename_a_team]
    locales [:en, :fr]
    persona :admin, "Administrator"
  end
end

defmodule AshJourneys.Test.LeaverManual do
  @moduledoc "Fixture: a manual of one journey, in English and French, for the tasks."

  use AshJourneys.Manual

  manual :leavers do
    title "Administering people and teams"
    journeys [:revoke_a_leavers_access]
    locales [:en, :fr]
    persona :admin, "Administrator"
    persona :leaver, "The person leaving"
  end
end

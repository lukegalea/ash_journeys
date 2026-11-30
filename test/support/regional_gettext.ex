defmodule AshJourneys.Test.RegionalGettext do
  @moduledoc false
  # The French catalogs of `AshJourneys.Test.Gettext`, filed under `fr_CA` only: a
  # host whose Gettext locale is not the journey's locale.
  use Gettext.Backend, otp_app: :ash_journeys, priv: "test/support/gettext_regional"
end

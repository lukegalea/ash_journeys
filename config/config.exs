import Config

# The package needs no configuration. In tests, the fixtures are Ash resources, and
# the fixture manuals (`AshJourneys.Manual`) hold journeys of these modules, read
# when they compile.
if config_env() == :test do
  config :ash, default_string_length_count: :codepoints
  config :ex_money, auto_start_exchange_rate_service: false
  config :ash_journeys, journeys: [AshJourneys.Test.Offboarding, AshJourneys.Test.TeamJourneys]
end

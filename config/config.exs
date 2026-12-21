import Config

# The package needs no configuration. In tests, the fixtures are Ash resources, and
# the fixture manuals (`AshJourneys.Manual`) hold journeys of these modules, read
# when they compile.
if config_env() == :test do
  config :ash, default_string_length_count: :codepoints
  config :ex_money, auto_start_exchange_rate_service: false
  config :ash_journeys, journeys: [AshJourneys.Test.Offboarding, AshJourneys.Test.TeamJourneys]
  # A test changes an :ash_journeys setting for its own process tree with
  # `ScopedEnv.Test.put_env/3`, not `Application.put_env/3`, and can then run async.
  config :scoped_env, process_overrides?: true
end

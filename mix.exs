defmodule AshJourneys.MixProject do
  use Mix.Project

  @version "0.1.0"

  def project do
    [
      app: :ash_journeys,
      version: @version,
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      description:
        "Declare a user journey once, checked against your Ash application when it compiles. Approved browser runs of it become how-to pages, in-app help and PDF manuals.",
      package: [
        licenses: ["MIT"],
        files: ~w(lib priv mix.exs README.md CHANGELOG.md usage-rules.md LICENSE)
      ],
      docs: [
        main: "readme",
        extras: [
          "README.md",
          "documentation/topics/declaring-journeys.md",
          "documentation/topics/runs-and-approval.md",
          "documentation/topics/pages-and-manuals.md",
          "documentation/topics/help-and-exports.md"
        ]
      ]
    ]
  end

  def application do
    [extra_applications: [:logger, :crypto]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp deps do
    [
      {:spark, "~> 2.7"},
      {:ash, "~> 3.39"},
      {:gettext, "~> 1.0"},
      {:expo, "~> 1.0"},
      {:jason, "~> 1.4"},
      {:jcs, "~> 0.2"},
      # Configuration is read through `ScopedEnv.get_env/3`, which is
      # `Application.get_env/3` unless the host's test build turns on per-test
      # overrides. Not on Hex, so pinned to a tag.
      {:scoped_env, github: "lukegalea/scoped_env", tag: "v0.3.0"},
      {:ash_a2ui, github: "lukegalea/ash_a2ui", optional: true},
      {:ash_bpmn, github: "lukegalea/ash_bpmn", optional: true},
      {:ash_state_machine, "~> 0.2", optional: true},
      {:ash_paper,
       github: "lukegalea/ash_paper",
       ref: "aceece6fbad97ef1e24593efd763b8696e71ee59",
       optional: true},
      {:ex_doc, "~> 0.38", only: :dev, runtime: false},
      {:jsv, "~> 0.26", only: :test, runtime: false},
      # The solver a resource with policies needs; a host brings its own.
      {:simple_sat, "~> 0.1", only: :test},
      {:sourceror, "~> 1.7", only: [:dev, :test], runtime: false}
    ]
  end
end

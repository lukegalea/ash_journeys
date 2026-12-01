# Compiled only with an ash_paper that has figures (AshPaper.Raster), the newest kernel this
# uses: an older one, kept by a project with `override: true`, skips it rather than failing.
if Code.ensure_loaded?(AshPaper.Raster) do
  defmodule AshJourneys.Manual.Paper.Layout do
    @moduledoc """
    The manual's layout (`manual.typ` beside this file): the title, a contents
    list, and a section per journey with its heading, its goal, its steps as an
    exact table with each step's figures in a full-width row after it, and its
    proof line. Compiled only when ash_paper is present.

    A host that renders manuals adds this module to
    `config :ash_paper, layouts: [...]`, so `mix paper.lock` locks its hash and a
    change to it shows as drift in the host's `priv/paper.lock.json`.
    """

    use AshPaper.Layout,
      key: :ash_journeys_manual,
      version: 2,
      path: Path.expand("manual.typ", __DIR__)
  end
end

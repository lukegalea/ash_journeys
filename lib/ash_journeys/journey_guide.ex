defmodule AshJourneys.JourneyGuide do
  @moduledoc """
  A resource fragment: the declared journeys as guides, one record per journey and
  locale, read from `AshJourneys.Index`.

      defmodule MyApp.Help.JourneyGuide do
        use MyApp.Resource,
          domain: MyApp.Help,
          data_layer: Ash.DataLayer.Simple,
          fragments: [AshJourneys.JourneyGuide]

        policies do
          policy action_type(:read) do
            authorize_if MyApp.Checks.CanOpenTheSurfaces
          end
        end
      end

  The fragment declares the attributes and three read actions, and nothing else:
  the host supplies the data layer (any; the reads are manual), the policies and
  any tenancy. The reads apply the query's filter, sort, offset and limit, so a
  filter a policy adds is honoured.

  ## What a read proves

  Proving a guide reads its approved run and checks every figure of it, so a read
  proves only what it has to. The parts of the filter that name nothing but `id`,
  `locale`, `kind` and `surfaces`, which the journey declares, apply first: a policy
  that filters on those leaves out the guides its reader may not see before any is
  proven. With a sort on those attributes, or none, the read then proves the guides in
  order and stops when the limit is met. A filter on any other attribute proves the
  guides it decides about, and a sort on one proves every guide the filter left.
  No proof is kept: each read proves the files as they are. Only the decoding of a
  figure is, by the digest of its bytes (`AshJourneys.Raster.measure/1`).

  ## Reads

    * `:read`, argument `locale`: every configured journey that declares the
      locale.
    * `:for_surface`, arguments `surface` and `locale`: those that open, land on
      or act on the surface (`AshJourneys.Index.for_surface/2`).
    * `:get`, arguments `id` and `locale`: one journey, or none.

  A journey whose purposes do not include `:docs` (`AshJourneys.Purpose`) is never a
  guide: `:read` and `:for_surface` leave it out, and `:get` of it fails, with the
  reason, for a reader whose policy admits its id. For any other it is not found.

  The journeys are those `config :ash_journeys, journeys: [...]` names
  (`AshJourneys.Lock.declared/0`), proven by the lock under the project root:
  `config :ash_journeys, root: :my_app` reads `priv/journeys/` from the
  application's directory (`Application.app_dir/1`), as a release ships it;
  `root: "/path"` reads it under that path; with neither, under the current
  directory, as the mix tasks do. A configuration that does not read (a module
  that declares no journeys, an unreadable lock) fails the read.

  ## Attributes

  `id` and `locale` are the primary key. `kind`, `surfaces` and `status` are
  always set. `status` is `:proven`, or `AshJourneys.Lock.verify/6`'s refusal
  (`:unapproved`, `:unrecorded`, `:stale`, `:altered` or `:drifted`) with its `reasons`. Only a
  proven guide has a `proof` (`AshJourneys.Index`'s `t:AshJourneys.Index.proof/0`:
  the approved run's commit, run id, browser and locale), a `title`, `goal` and
  `outcome`, and `steps` (`t:AshJourneys.Index.step/0`: narration as the approved
  run recorded it, figures by digest); for any other status they are `nil`.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :locale, :string, primary_key?: true, allow_nil?: false, public?: true

    attribute :kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:how_to, :tutorial]]

    attribute :surfaces, {:array, :string}, allow_nil?: false, public?: true

    attribute :status, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:proven, :unapproved, :unrecorded, :stale, :altered, :drifted]]

    attribute :reasons, {:array, :string}, allow_nil?: false, public?: true
    attribute :proof, :map, public?: true
    attribute :title, :string, public?: true
    attribute :goal, :string, public?: true
    attribute :outcome, :string, public?: true
    attribute :steps, {:array, :map}, public?: true
  end

  actions do
    read :read do
      argument :locale, :string, allow_nil?: false
      manual AshJourneys.JourneyGuide.Read
    end

    read :for_surface do
      argument :surface, :string, allow_nil?: false
      argument :locale, :string, allow_nil?: false
      manual AshJourneys.JourneyGuide.Read
    end

    read :get do
      get? true
      argument :id, :string, allow_nil?: false
      argument :locale, :string, allow_nil?: false
      manual AshJourneys.JourneyGuide.Read
    end
  end
end

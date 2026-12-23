defmodule AshJourneys.AnchorProvider do
  @moduledoc """
  How an app's screens are addressed. Each app a journey module walks
  (`use AshJourneys.Journeys, apps: …`) names a provider, with options:

      apps: [
        main: [surfaces: MyApp.Journeys.Surfaces],
        second: [
          surfaces: MyApp.Journeys.SecondSurfaces,
          anchors: {AshJourneys.Anchors.Dom, manifest: "priv/anchors/second.json"}
        ]
      ]

  An app that names none is drawn with A2UI (`AshJourneys.Anchors.A2ui`).
  `AshJourneys.Anchors.Dom` addresses any other app through a JSON manifest of
  anchors.

  ## What a provider answers

    * `c:init/2` builds its state from its options when the journey module
      compiles. A file it reads then is one of `c:external_resources/1`, so editing
      it recompiles the module.
    * `c:step_kinds/1` lists the step kinds the app supports (`t:step_kind/0`). A
      step of another kind on the app fails compilation, naming the app and the
      kinds it has.
    * `c:verify_step/3` checks each step on the app against what it declares: its
      surfaces and anchors. It returns problems in the shape the verifiers collect
      (`t:problem/0`): an error, or a blocker for something the host does not
      declare yet (`AshJourneys.Pending`).
    * `c:locator/4` (optional) tells a runner how to find an anchor on a page, for
      providers whose anchors are not A2UI ones.

  The checks shared by every app (personas, bindings, `await`, `expect request`,
  process tasks' bindings) stay in the verifiers.
  """

  alias AshJourneys.Dsl.{
    Await,
    Back,
    Click,
    Expect,
    Figure,
    Fill,
    NextStep,
    Open,
    OpenRow,
    Page,
    PrimaryAction,
    Press,
    Reveal,
    RowAction,
    Say,
    Search,
    Select,
    SelectCard,
    Sort,
    Submit,
    Tab
  }

  alias AshJourneys.Ui

  @typedoc """
  A kind of step a provider may support:

    * A2UI steps: `:row_action`, `:press` (a pinned act), `:expect_refused`, `:fill_form` (`fill` of an A2UI form),
      `:next_step`, `:back`, `:submit`, `:open_row`, `:search`, `:primary_action`,
      `:reveal`, `:select_card`, `:tab`, `:sort`, `:page`, `:figure_frame` (a
      figure framing anything but the page, or highlighting a row), `:expect_shows`,
      `:expect_trace` and `:label` (a `ui/1` narration binding naming a part of a
      surface).
    * DOM steps: `:click`, `:fill` (`fill anchor, with: value`), `:select`,
      `:expect_text` and `:expect_row`.
    * Steps any app may support: `:open`, `:figure` (of the whole page), `:await`,
      `:expect_record`, `:expect_lands_on`, `:expect_task` and `:expect_request`.
  """
  @type step_kind :: atom()

  @typedoc """
  A problem `c:verify_step/3` finds: an error, or `{:blocker, blocker, error}`
  when what the step names is not declared yet (`t:AshJourneys.Pending.blocker/0`).
  """
  @type problem ::
          Spark.Error.DslError.t()
          | {:blocker, AshJourneys.Pending.blocker(), Spark.Error.DslError.t()}

  @typedoc """
  Where a step is verified: the DSL state (`dsl`), the app's surface registry
  (`registry`), the host's process registry (`processes`), the step's path
  (`path`) and name (`step`), the surface its persona is on (`surface`), and the
  app (`app`).
  """
  @type context :: %{
          dsl: map(),
          registry: module(),
          processes: module() | nil,
          path: [atom()],
          step: atom(),
          surface: atom() | nil,
          app: atom()
        }

  @typedoc """
  How a runner finds an anchor on a page: by test id, or by ARIA role and the
  accessible name it has in a locale. A row anchor adds `key_attribute`, the
  attribute each row holds its record's key in. A scoped anchor adds `scope`, the
  test ids of the elements it is inside, outermost first: the runner looks for
  each inside the one before, and for the anchor inside the last.
  """
  @type locator ::
          %{
            required(:testid) => String.t(),
            optional(:key_attribute) => String.t(),
            optional(:scope) => [String.t(), ...]
          }
          | %{
              required(:role) => String.t(),
              required(:name) => String.t(),
              optional(:key_attribute) => String.t(),
              optional(:scope) => [String.t(), ...]
            }

  @doc """
  The provider's state, built from `opts` while journey module `context.module`
  compiles, for app `context.app`; an error message fails compilation.
  """
  @callback init(opts :: keyword(), context :: %{app: atom(), module: module()}) ::
              {:ok, state :: term()} | {:error, String.t()}

  @doc "The files `c:init/2` read, which recompile the journey module when edited."
  @callback external_resources(state :: term()) :: [Path.t()]

  @doc "The step kinds the app supports."
  @callback step_kinds(state :: term()) :: [step_kind()]

  @doc """
  The problems of `step` on the app. `step.body` holds only the entities whose
  kinds the app supports; the verifiers report the others.
  """
  @callback verify_step(step :: AshJourneys.Dsl.Step.t(), context(), state :: term()) ::
              [problem()]

  @doc """
  How to find the anchor `id` on `surface` in `locale`, or an error naming what is
  missing. Called by a runner, not at compile time.
  """
  @callback locator(state :: term(), surface :: atom() | nil, id :: String.t(), locale :: atom()) ::
              {:ok, locator()} | {:error, String.t()}

  @optional_callbacks external_resources: 1, locator: 4

  @doc """
  The step kinds a body entity or a narration entity is, in the order it has
  them. An `expect` is one kind per thing it expects.
  """
  @spec kinds(struct()) :: [step_kind()]
  def kinds(%Open{}), do: [:open]
  def kinds(%RowAction{}), do: [:row_action]
  def kinds(%Press{}), do: [:press]
  def kinds(%Fill{anchor: nil}), do: [:fill_form]
  def kinds(%Fill{}), do: [:fill]
  def kinds(%NextStep{}), do: [:next_step]
  def kinds(%Back{}), do: [:back]
  def kinds(%Submit{}), do: [:submit]
  def kinds(%OpenRow{}), do: [:open_row]
  def kinds(%Search{}), do: [:search]
  def kinds(%PrimaryAction{}), do: [:primary_action]
  def kinds(%Reveal{}), do: [:reveal]
  def kinds(%SelectCard{}), do: [:select_card]
  def kinds(%Tab{}), do: [:tab]
  def kinds(%Sort{}), do: [:sort]
  def kinds(%Page{}), do: [:page]
  def kinds(%Click{}), do: [:click]
  def kinds(%Select{}), do: [:select]
  def kinds(%Await{}), do: [:await]
  def kinds(%Figure{frame: :page, highlight: nil}), do: [:figure]
  def kinds(%Figure{}), do: [:figure_frame]

  def kinds(%Expect{} = e) do
    [
      {e.trace != [] or e.one_correlation or e.audit, :expect_trace},
      {e.record != nil, :expect_record},
      {e.lands_on != nil, :expect_lands_on},
      {e.shows != [], :expect_shows},
      {e.task != nil, :expect_task},
      {e.text != [], :expect_text},
      {e.row != nil, :expect_row},
      {e.request != [], :expect_request},
      {e.refused, :expect_refused}
    ]
    |> Enum.filter(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  def kinds(%Say{bindings: bindings}) do
    if Enum.any?(bindings, &match?({_name, %Ui{target: target}} when is_tuple(target), &1)),
      do: [:label],
      else: []
  end

  def kinds(_entity), do: []
end

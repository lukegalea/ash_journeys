defmodule AshJourneys.Probe do
  @moduledoc """
  The host's answer to `await`: whether a record is visible yet to an app.

      step :seen_in_the_list, as: :admin, in: :main do
        await visible: {:item, :item}, within: 5_000
        open :items
      end

  A record one app writes may reach another app later: through a projection, a
  queue or a cache. `await` waits for that cause, not for the screen to change.
  The probe says whether the record bound to `binding` is visible as `kind` to
  `app`, and, while it is not, how far it has got (`{:pending, stage}`).

  `await/7` asks it until it says `:visible` or `within` milliseconds pass,
  backing off from 10 ms to 250 ms between asks. The result is a measurement (how
  long it waited and how often it asked) a runner records with the step. Running
  out of time is never a pass: the runner errors the step, naming the last stage
  the probe reported.

  A module names its probe with `use AshJourneys.Journeys, probe: …`; a journey
  that awaits needs one.
  """

  @typedoc "What `c:visible/4` answers."
  @type answer :: :visible | {:pending, stage :: term()} | {:error, reason :: term()}

  @typedoc "How long an `await` waited, how often it asked, and where it stalled when it timed out."
  @type measurement :: %{
          required(:waited_ms) => non_neg_integer(),
          required(:attempts) => pos_integer(),
          optional(:stalled_at) => term()
        }

  @doc """
  Whether `record`, bound to the journey's binding, is visible as `kind` to app
  `app`. `context` carries the run's `bindings` (every bound record, by name) and
  the `persona` taking the step.
  """
  @callback visible(app :: atom(), kind :: atom(), record :: term(), context :: map()) :: answer()

  @doc "The kinds the probe answers for. Optional: without it, every kind is accepted."
  @callback kinds() :: [atom()]

  @optional_callbacks kinds: 0

  @initial_backoff 10
  @max_backoff 250

  @doc """
  Asks `probe` until `record` is visible as `kind` to `app`, for at most `within`
  milliseconds. `{:ok, measurement}` when it became visible, `{:timeout,
  measurement}` with `stalled_at` (the last pending stage) when time ran out, and
  `{:error, reason, measurement}` when the probe failed.

  `opts` take `:clock` and `:sleep` (functions) for tests.
  """
  @spec await(module(), atom(), atom(), term(), pos_integer(), map(), keyword()) ::
          {:ok, measurement()}
          | {:timeout, measurement()}
          | {:error, term(), measurement()}
  def await(probe, app, kind, record, within, context, opts \\ []) do
    clock = Keyword.get(opts, :clock, fn -> System.monotonic_time(:millisecond) end)
    sleep = Keyword.get(opts, :sleep, &Process.sleep/1)
    started = clock.()

    ask(
      probe,
      {app, kind, record, context},
      %{started: started, within: within},
      1,
      @initial_backoff,
      clock,
      sleep
    )
  end

  defp ask(probe, {app, kind, record, context} = question, limits, attempt, backoff, clock, sleep) do
    answer = probe.visible(app, kind, record, context)
    waited = clock.() - limits.started

    case answer do
      :visible ->
        {:ok, %{waited_ms: waited, attempts: attempt}}

      {:error, reason} ->
        {:error, reason, %{waited_ms: waited, attempts: attempt}}

      {:pending, stage} ->
        left = limits.within - waited

        if left <= 0 do
          {:timeout, %{waited_ms: waited, attempts: attempt, stalled_at: stage}}
        else
          sleep.(min(backoff, left))
          ask(probe, question, limits, attempt + 1, min(backoff * 2, @max_backoff), clock, sleep)
        end

      other ->
        {:error, {:bad_answer, other}, %{waited_ms: waited, attempts: attempt}}
    end
  end
end

defmodule AshJourneys.Pending do
  @moduledoc """
  A journey that cannot run yet. A team may write every journey of a story before
  the application can run all of them: some need a screen anchor, a table or a
  world record that does not exist yet. Such a journey says why with `pending`:

      journey :restore_an_archived_record do
        pending "needs archived records in the demo world"
        # …
      end

  ## Compiled and verified, with blockers

  A pending journey is verified like any other. Only a reference the host does not
  declare yet is collected as one of its blockers (`AshJourneys.Info.blockers/2`)
  instead of failing:

    * a surface id that is not in the host's `AshJourneys.SurfaceRegistry`;
    * a row action, table, form, section, field of a form or section, step of a
      stepped form, table primary action, or anchor id that is not in the
      `AshA2ui.Manifest` the surface declares;
    * an anchor id that is not in the DOM manifest of an app addressed by
      `AshJourneys.Anchors.Dom`, and a surface that app's registry does not have;
    * a world binding the world cannot supply, when the world says which it can
      (`c:AshJourneys.World.supplies?/1`).

  A blocker on a step that walks an app other than the module's default app names
  that app as `app`.

  Everything else fails exactly as it does for a journey that is not pending: an
  unknown step kind, a step kind its app does not support, a CSS selector where an
  anchor id belongs, a misspelt persona or binding, a malformed option, missing
  narration, an anchor of another kind than the step needs, a `fill` value that does
  not cast, a trace naming an action the resource does not have, a process task.

  A pending journey with no blocker left fails verification, saying it is ready to
  run, until `pending` is removed: nothing stays pending by oversight.

  ## Never evidence

  A pending journey is never run, approved or published. `refusal/1` gives the
  reason every path that would do so refuses it with: approval refuses its run,
  `AshJourneys.Lock.verify/6` refuses it as `:pending`, `mix ash_journeys.lock`
  reports it once and passes, the export, guides, help and tours leave it out, and a
  manual may not hold it. A runner reads `reason/1` and skips it, naming its
  blockers.
  """

  @typedoc """
  What a pending journey waits for. `kind` is what is missing (`:surface`,
  `:row_action`, `:table`, `:form`, `:section`, `:field`, `:step`,
  `:primary_action`, `:pinned_act`, `:anchor` or `:binding`), `id` names it as the journey
  does, `surface` is the surface it was looked for on (`nil` for a surface or a
  binding), `step` is the step that names it (`nil` for a binding), and `message`
  is the error the journey would fail with were it not pending. `app` is there
  only for a step on an app other than the default one.
  """
  @type blocker :: %{
          required(:kind) => atom(),
          required(:id) => term(),
          required(:surface) => atom() | nil,
          required(:step) => atom() | nil,
          required(:message) => String.t(),
          optional(:app) => atom()
        }

  @doc "The pending reason of the journey whose IR is `ir`, or `nil` when it is not pending."
  @spec reason(map()) :: String.t() | nil
  def reason(%{"pending" => reason}) when is_binary(reason), do: reason
  def reason(%{}), do: nil

  @doc "Whether the journey whose IR is `ir` is pending."
  @spec pending?(map()) :: boolean()
  def pending?(ir), do: reason(ir) != nil

  @doc """
  Why the journey whose IR is `ir` is not run, approved or published because it is
  pending, or `nil` when it is not pending. The reason does not name the journey.
  """
  @spec refusal(map()) :: String.t() | nil
  def refusal(ir) do
    case reason(ir) do
      nil -> nil
      reason -> "pending (#{reason}); a pending journey is never run, approved or published"
    end
  end

  @doc "A blocker as one line: what is missing, and the step that names it."
  @spec describe(blocker()) :: String.t()
  def describe(%{step: nil, message: message}), do: message
  def describe(%{step: step, message: message}), do: "step #{inspect(step)}: #{message}"
end

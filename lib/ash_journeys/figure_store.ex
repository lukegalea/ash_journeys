defmodule AshJourneys.FigureStore do
  @moduledoc """
  Where the host archives the figures of an approved run, addressed by their SHA-256.
  This package only declares the contract.

  The store takes only figures of the run the lock approves for the journey now. A figure
  is archived after approval, never while a run captures it.
  """

  @typedoc """
  Names the figure. Every key is required:

    * `:journey`, the journey id;
    * `:locale`, the locale of the approved run;
    * `:run`, the approved run's id;
    * `:step` and `:figure`, the step and figure names.

  A host may read more keys of its own.
  """
  @type meta :: %{
          required(:journey) => String.t(),
          required(:locale) => String.t(),
          required(:run) => String.t(),
          required(:step) => String.t(),
          required(:figure) => String.t(),
          optional(atom()) => term()
        }

  @doc """
  Archives one figure of the approved run `meta` names. Returns the figure's reference,
  its `file_sha256`.

  Returns `{:error, _}`, and stores nothing, when `meta` lacks a key, the run is not the
  one the lock approves now, the figure is not in it, or the bytes do not hash to the
  lock's record. It does not raise on its input.
  """
  @callback put(bytes :: binary(), meta :: meta()) :: {:ok, ref :: String.t()} | {:error, term()}

  @doc "The bytes stored under `ref`."
  @callback fetch(ref :: String.t()) :: {:ok, binary()} | {:error, :not_found | term()}
end

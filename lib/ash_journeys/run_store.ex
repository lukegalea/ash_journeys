defmodule AshJourneys.RunStore do
  @moduledoc """
  Where the host keeps every run a runner recorded, durably: each run's
  manifest and figures, whether or not the run passed, and whether or not it is
  evidence (`AshJourneys.RunEvidence`). Approval for documentation does not use
  it and is not changed by it; `AshJourneys.FigureStore` is the archive of
  approved figures. This package only declares the contract.

  A store:

    * keys a run by `AshJourneys.RunEvidence.key/1` (run id, journey, locale,
      attempt), and refuses a second run under a key it holds, whatever its
      bytes: a replayed or re-recorded run never stands in for one kept;
    * reads the manifest back (`AshJourneys.Manifest.decode/1`) and refuses one
      that does not read, including one whose snapshot is over the bound or
      holds a token-shaped value (`AshJourneys.Manifest.Measurement`);
    * refuses a run whose tree names no full commit SHA: it cannot be keyed to
      a tree. A run from a dirty tree, or that is not evidence for any other
      reason, is kept marked `not evidence`, with the reasons;
    * stores the manifest's bytes, and each figure's bytes only when they hash
      to the manifest's `file_sha256`, each as an immutable version that is
      never overwritten, and reads each back: the digest read back must equal
      the digest written.

  Refusals are `{:error, {:refused, code, message}}`, with `code` one of
  `refusal_codes/0`.
  """

  @refusal_codes [
    :unreadable,
    :unknown_tree,
    :duplicate_run,
    :missing_figure,
    :figure_mismatch,
    :digest_mismatch
  ]

  @typedoc "Why a store refused a run."
  @type refusal :: {:refused, atom(), String.t()}

  @doc "The codes a store refuses a run with."
  @spec refusal_codes() :: [atom()]
  def refusal_codes, do: @refusal_codes

  @doc """
  Stores the run whose manifest and figures are in the directory `dir` (a
  runner's candidate directory, `AshJourneys.Run`). Returns the run's reference:
  its manifest's SHA-256.
  """
  @callback put(dir :: Path.t(), opts :: keyword()) ::
              {:ok, ref :: String.t()} | {:error, refusal() | term()}

  @doc "The manifest bytes stored under `ref`."
  @callback fetch(ref :: String.t()) :: {:ok, binary()} | {:error, :not_found | term()}
end

defmodule AshJourneys.Purpose do
  @moduledoc """
  What a journey is for. A journey declares one or more purposes with `purpose`:

    * `:docs`: it documents the application. It needs a `kind` and narration on
      every step, its runs are approved into the lock, and it is published: guides,
      tours, help articles, manuals and the exported pages;
    * `:acceptance`: its runs are evidence that the application meets its
      acceptance criteria;
    * `:regression`: it runs to catch breakage.

  A journey may have several. `[:docs]` is the default, and it is left out of the
  IR, so a journey that declares no purpose has exactly the IR, and the hash, it had
  before purposes existed. Any other set is in the IR as `"purpose"`, a list of
  strings in the order of `all/0`, whatever order the declaration wrote them in.

  A journey whose purposes do not include `:docs` is never approved or published.
  Every path that would approve or publish one refuses it with `refusal/1`'s
  reason (`AshJourneys.Lock.verify/6` refuses it as `:not_docs`), and the paths
  that list journeys for a reader (`AshJourneys.Index.for_surface/2`, the guide
  reads) leave it out.
  """

  @all [:docs, :acceptance, :regression]
  @default [:docs]

  @typedoc "A journey's purpose."
  @type t :: :docs | :acceptance | :regression

  @doc "Every purpose, in the order the IR lists them."
  @spec all() :: [t()]
  def all, do: @all

  @doc "The purposes of a journey that declares none."
  @spec default() :: [t()]
  def default, do: @default

  @doc """
  The purposes of the journey whose IR is `ir`, in the order of `all/0`: its
  `"purpose"`, or `default/0` when the IR has none. Raises `ArgumentError` for a
  purpose this version does not know, which no verified declaration has.
  """
  @spec of(map()) :: [t()]
  def of(%{"purpose" => purposes}) when is_list(purposes), do: Enum.map(purposes, &purpose!/1)

  def of(%{"purpose" => other}),
    do: raise(ArgumentError, "purpose #{inspect(other)} is not a list")

  def of(%{}), do: @default

  @doc "Whether the journey whose IR is `ir` is a documentation journey: its purposes include `:docs`."
  @spec docs?(map()) :: boolean()
  def docs?(ir), do: :docs in of(ir)

  @doc """
  The IR value for `purposes` (a declaration's list): `nil` for the default, which
  the IR leaves out, or else the purposes as strings in the order of `all/0`.
  """
  @spec ir(nil | [t()]) :: [String.t()] | nil
  def ir(purposes) do
    case canonical(purposes || @default) do
      @default -> nil
      purposes -> Enum.map(purposes, &Atom.to_string/1)
    end
  end

  @doc "`purposes` once each, in the order of `all/0`."
  @spec canonical([t()]) :: [t()]
  def canonical(purposes), do: Enum.filter(@all, &(&1 in purposes))

  @doc """
  Why the journey whose IR is `ir` is not approved or published, or `nil` when it
  is a documentation journey. The reason does not name the journey.
  """
  @spec refusal(map()) :: String.t() | nil
  def refusal(ir) do
    if docs?(ir),
      do: nil,
      else:
        "not a documentation journey: its purposes are #{Enum.join(of(ir), ", ")}; " <>
          "only a journey whose purposes include docs is approved or published"
  end

  defp purpose!(name) when is_binary(name) do
    case Enum.find(@all, &(Atom.to_string(&1) == name)) do
      nil -> raise ArgumentError, "#{inspect(name)} is not a journey purpose"
      purpose -> purpose
    end
  end

  defp purpose!(other), do: raise(ArgumentError, "#{inspect(other)} is not a journey purpose")
end

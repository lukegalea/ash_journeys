defmodule AshJourneys.Dsl.Fill do
  @moduledoc """
  Fills fields of a form, by its A2UI manifest id (`"form.create"` or
  `"form.update"`), on the surface the persona is on. Each value is cast against
  the input of the form's Ash action it fills when the journey compiles.

  On an app addressed by a DOM manifest (`AshJourneys.Anchors.Dom`),
  `fill anchor, with: value` types `value` into the input the anchor names. Such a
  fill has `anchor` and `with`, and no `form`.
  """

  defstruct [:form, :anchor, :with, values: [], __spark_metadata__: nil]

  @type t :: %__MODULE__{
          form: String.t() | nil,
          anchor: String.t() | nil,
          with: String.t() | nil,
          values: keyword()
        }

  @doc false
  # `fill "anchor", with: "value"` is a DOM fill: its only value is `with`.
  def transform(%__MODULE__{form: anchor, values: [with: value]} = fill),
    do: {:ok, %{fill | form: nil, anchor: anchor, with: value, values: []}}

  def transform(fill), do: {:ok, fill}
end

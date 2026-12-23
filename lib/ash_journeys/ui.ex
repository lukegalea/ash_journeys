defmodule AshJourneys.Ui do
  @moduledoc """
  A reference to a label the application renders, for narration to interpolate:

      say "Open %{surface} and choose %{action}.",
        surface: ui(:users),
        action: ui({:row_action, "people.deactivate"})

  Each is resolved for the locale being rendered, from the `AshA2ui.Manifest` of
  the surface the step's persona is on (a surface id names its own surface):

    * `ui(surface_id)`: the surface's title;
    * `ui({:row_action, id})`: the row action's button text;
    * `ui({:field, form_or_section, name})`: a field's label, in the form
      (`"form.create"`, `"form.update"`) or the section (its anchor) named;
    * `ui({:step, form, step})`: a stepped form's step title;
    * `ui({:press, act})`: the button text of a pinned act;
    * `ui({:primary_action, table})`: the table's primary row action's label;
    * `ui({:section, id})`: a section nav entry's text.

  A renamed button therefore renames itself in every locale's documentation, and
  an unknown reference fails verification.
  """

  defstruct [:target]

  @type target ::
          atom()
          | {:row_action, String.t()}
          | {:press, atom()}
          | {:field, String.t(), atom()}
          | {:step, String.t(), String.t()}
          | {:primary_action, String.t()}
          | {:section, String.t()}

  @type t :: %__MODULE__{target: target()}

  @doc "A reference to the label of a surface or of something on it (see the moduledoc)."
  @spec ui(target()) :: t()
  def ui(target) when is_atom(target), do: %__MODULE__{target: target}
  def ui({:row_action, id} = target) when is_binary(id), do: %__MODULE__{target: target}
  def ui({:press, act} = target) when is_atom(act), do: %__MODULE__{target: target}

  def ui({:field, container, name} = target) when is_binary(container) and is_atom(name),
    do: %__MODULE__{target: target}

  def ui({:step, form, step} = target) when is_binary(form) and is_binary(step),
    do: %__MODULE__{target: target}

  def ui({kind, id} = target) when kind in [:primary_action, :section] and is_binary(id),
    do: %__MODULE__{target: target}

  def ui(other) do
    raise ArgumentError,
          "ui/1 takes a surface id, {:row_action, id}, {:press, act}, {:field, form_or_section, name}, " <>
            "{:step, form, step}, {:primary_action, table} or {:section, id}, got: " <>
            inspect(other)
  end
end

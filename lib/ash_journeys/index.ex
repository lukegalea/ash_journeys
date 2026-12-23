defmodule AshJourneys.Index do
  @moduledoc """
  The declared journeys as data a reader can look up: what each one references,
  which ones walk a surface, and which run proves each one in a locale.

  In-app help, "How do I…" on a surface and agent tools ask the same three
  questions: which journeys walk this surface (`for_surface/2`), what does one say
  (`guide/5`), and which run proves it (`status/5`). Every function is pure data
  over the declared journeys (`AshJourneys.Lock.declared/1`) and the lock
  (`AshJourneys.Lock`); none reads a run in progress.

  ## The rule

  A journey says something only in a locale an approved run still proves it in
  (`AshJourneys.Lock.verify/6`). `status/5` is that verdict. `guide/5` gives a
  journey's title, goal, outcome and steps only when it is proven, and then
  takes the text from what the approved run recorded (`AshJourneys.Manifest`'s
  `texts`), which `verify/6` has just checked still resolves the same. A journey
  that is not proven gives its id, kind, surfaces, status and the reasons, and
  nothing it would say.

  A journey whose purposes do not include `:docs` (`AshJourneys.Purpose`) is never
  proven: `status/5` and `guide/5` give it the refusal `:not_docs`, with its
  reason, and `for_surface/2` leaves it out. Nor is a pending journey
  (`AshJourneys.Pending`): its refusal is `:pending`.

  The commit a proof names is the one the approved run's manifest recorded, never
  the repository's current state: nothing here reads git.
  """

  alias AshJourneys.{Info, Lock, Manifest, Pending, Purpose, SurfaceLookup, Transitions}

  # The body node types that act on the surface the persona is on.
  @acts ~w(row_action press fill next_step back submit open_row search) ++
          ~w(primary_action reveal select_card tab sort page)

  @typedoc "A declared journey, as `AshJourneys.Lock.declared/1` gives each one."
  @type journey :: %{
          required(:module) => module(),
          required(:ir) => map(),
          optional(atom()) => term()
        }

  @typedoc """
  What a journey references (`references/1`). Surface, table and row action ids
  are the IR's strings.

    * `opens`: the surfaces a step opens;
    * `lands_on`: the surfaces a step expects its persona to land on, or goes back
      to in the browser's history;
    * `acts_on`: the surfaces a step performs a row action on, fills, walks or
      submits a form on, opens or searches a table row on, or acts on through one
      of the manifest's anchors (a primary action, a reveal, a card, a tab, a sort
      or a page);
    * `surfaces`: all three, once each;
    * `tables`: the tables a figure frames, a row action belongs to, or a step
      opens a row of or searches;
    * `row_actions`: each row action with its table, and the Ash resource and
      action it runs, from the surface's A2UI manifest;
    * `pinned_acts`: each pinned act a step presses, with the Ash resource and
      action it runs (`nil` for a link; act names are the IR's strings), from the surface's A2UI
      manifest;
    * `forms`: each form a step submits, with the Ash resource and action it
      runs, from the surface's A2UI manifest;
    * `transitions`: each state-machine edge (`AshStateMachine`) a row action, a
      pressed act or a submitted form may take, as the resource, the Ash action and the states it
      leaves and enters, one entry per pair. It is what the action declares; which
      edge a run takes depends on the seeded world (`AshJourneys.Preflight.check_world/4`);
    * `tasks`: each process task a step expects (`expect task:`), with its state
      and the binding whose process instance it is in.

  Every list is sorted and holds each item once.
  """
  @type references :: %{
          opens: [String.t()],
          lands_on: [String.t()],
          acts_on: [String.t()],
          surfaces: [String.t()],
          tables: [%{surface: String.t(), table: String.t()}],
          row_actions: [
            %{
              surface: String.t(),
              id: String.t(),
              table: String.t(),
              resource: module(),
              action: atom()
            }
          ],
          pinned_acts: [
            %{surface: String.t(), act: String.t(), resource: module(), action: atom()}
          ],
          forms: [
            %{surface: String.t(), id: String.t(), resource: module(), action: atom()}
          ],
          transitions: [Transitions.edge()],
          tasks: [
            %{
              process: String.t(),
              task: String.t(),
              state: :waiting | :completed,
              subject: String.t()
            }
          ]
        }

  @typedoc "Which approved run proves a journey in a locale, from its manifest."
  @type proof :: %{
          commit: String.t(),
          run_id: String.t(),
          browser: %{name: String.t(), version: String.t()},
          locale: String.t()
        }

  @typedoc """
  A journey's verdict in a locale: proven, with the run that proves it, or not,
  with `AshJourneys.Lock.verify/6`'s refusal and reasons.
  """
  @type status :: {:proven, proof()} | {:not_proven, Lock.refusal(), [String.t()]}

  @typedoc """
  A journey in one locale, as a guide shows it (`guide/5`). `title`, `goal`,
  `outcome` and `steps` are `nil` unless `status` is `:proven`, and `proof` is
  `nil` unless it is; `reasons` is `[]` when it is. `kind` is `nil` only for a
  journey that is not a documentation journey, which is never proven.
  """
  @type guide :: %{
          id: String.t(),
          kind: atom() | nil,
          locale: String.t(),
          surfaces: [String.t()],
          status: :proven | Lock.refusal(),
          reasons: [String.t()],
          proof: proof() | nil,
          title: String.t() | nil,
          goal: String.t() | nil,
          outcome: String.t() | nil,
          steps: [step()] | nil
        }

  @typedoc """
  One step of a proven guide: its narration as the approved run recorded it (a
  `say` with its `ui/1` labels filled in, and those labels by binding name; a
  `note` with its kind), and its figures by the digest of the approved file
  (`file_sha256`), which is also the name `mix ash_journeys.export` publishes it
  under.
  """
  @type step :: %{
          name: String.t(),
          as: String.t(),
          surface: String.t() | nil,
          narration: [
            %{type: :say, text: String.t(), labels: %{String.t() => String.t()}}
            | %{type: :note, kind: atom(), text: String.t()}
          ],
          figures: [
            %{name: String.t(), digest: String.t(), width: pos_integer(), height: pos_integer()}
          ]
        }

  @doc """
  What `journey` references. Row actions and submitted forms are resolved through
  the surface's A2UI manifest (`AshA2ui.Manifest`), so ash_a2ui must be loaded for
  a journey that names any; a row action or form the surface no longer has is an
  error, never a missing reference.
  """
  @spec references(journey()) :: {:ok, references()} | {:error, [String.t()]}
  def references(%{module: module, ir: ir}) do
    registry = Info.surface_registry(module)

    {row_actions, action_problems} = resolve(ir, "row_action", "id", &row_action(&1, registry))
    {forms, form_problems} = resolve(ir, "submit", "form", &form(&1, registry))
    {acts, act_problems} = resolve(ir, "press", "act", &pinned_act(&1, registry))

    case action_problems ++ form_problems ++ act_problems do
      [] ->
        row_actions = row_actions |> Enum.map(&elem(&1, 1)) |> Enum.sort()
        forms = forms |> Enum.map(&elem(&1, 1)) |> Enum.sort()
        pinned_acts = acts |> Enum.map(&elem(&1, 1)) |> Enum.sort()
        runs = row_actions ++ Enum.reject(pinned_acts, &is_nil(&1.action)) ++ forms
        %{opens: opens, lands_on: lands_on, acts_on: acts_on} = surface_refs(ir)

        named =
          for %{"type" => type} = item <- body(ir),
              type in ~w(open_row search),
              do: %{surface: item["surface"], table: item["table"]}

        framed =
          for %{"type" => "figure", "frame" => %{"type" => "table"} = frame} <- body(ir),
              do: %{surface: frame["surface"], table: frame["table"]}

        tables = for action <- row_actions, do: %{surface: action.surface, table: action.table}

        {:ok,
         %{
           opens: opens,
           lands_on: lands_on,
           acts_on: acts_on,
           surfaces: Enum.sort(Enum.uniq(opens ++ lands_on ++ acts_on)),
           tables: Enum.sort(Enum.uniq(framed ++ tables ++ named)),
           row_actions: row_actions,
           pinned_acts: pinned_acts,
           forms: forms,
           transitions:
             runs
             |> Enum.flat_map(&Transitions.edges(&1.resource, &1.action))
             |> Enum.uniq()
             |> Enum.sort(),
           tasks:
             for(
               %{"type" => "task"} = task <- body(ir),
               uniq: true,
               do: %{
                 process: task["process"],
                 task: task["task"],
                 state: String.to_existing_atom(task["state"]),
                 subject: task["subject"]
               }
             )
             |> Enum.sort()
         }}

      problems ->
        {:error, Enum.flat_map(problems, &elem(&1, 1))}
    end
  end

  # Each `type` node of the IR, once per surface and `key`, resolved by `resolve`.
  defp resolve(ir, type, key, resolve) do
    ir
    |> body()
    |> Enum.filter(&(&1["type"] == type))
    |> Enum.uniq_by(&{&1["surface"], &1[key]})
    |> Enum.map(resolve)
    |> Enum.split_with(&match?({:ok, _}, &1))
  end

  defp form(%{"surface" => surface, "form" => id}, registry) do
    with {:ok, surface_id} <- surface_id(surface),
         {:ok, manifest} <- SurfaceLookup.declared(registry, surface_id),
         {:ok, form} <- SurfaceLookup.form(manifest, id, surface_id) do
      {:ok, %{surface: surface, id: id, resource: form.resource, action: form.ash_action}}
    else
      {:error, problem} -> {:error, ["form #{id}: #{problem}"]}
    end
  end

  defp pinned_act(%{"surface" => surface, "act" => name}, registry) do
    with {:ok, surface_id} <- surface_id(surface),
         {:ok, manifest} <- SurfaceLookup.declared(registry, surface_id),
         {:ok, act_name} <- act_name(name),
         {:ok, act} <- SurfaceLookup.pinned_act(manifest, act_name, surface_id) do
      {:ok, %{surface: surface, act: name, resource: manifest.resource, action: act.ash_action}}
    else
      {:error, problem} -> {:error, ["pinned act #{name}: #{problem}"]}
    end
  end

  # An act name in an IR names a declared act, so its atom exists.
  defp act_name(name) do
    {:ok, String.to_existing_atom(name)}
  rescue
    ArgumentError -> {:error, "#{inspect(name)} is not an act"}
  end

  defp row_action(%{"surface" => surface, "id" => id}, registry) do
    with {:ok, surface_id} <- surface_id(surface),
         {:ok, manifest} <- SurfaceLookup.manifest(registry, surface_id, []),
         {:ok, action} <- SurfaceLookup.row_action(manifest, id, surface_id) do
      {:ok,
       %{
         surface: surface,
         id: id,
         table: action.table,
         resource: action.resource,
         action: action.ash_action
       }}
    else
      {:error, problem} -> {:error, ["row action #{id}: #{problem}"]}
    end
  end

  # A surface id in an IR names a registered surface, so its atom exists.
  defp surface_id(surface) when is_binary(surface) do
    {:ok, String.to_existing_atom(surface)}
  rescue
    ArgumentError -> {:error, "#{inspect(surface)} is not a surface"}
  end

  defp surface_id(nil), do: {:error, "its persona has no surface open"}

  @doc """
  The ids of the `declared` documentation journeys (`AshJourneys.Purpose.docs?/1`)
  that open, land on or act on `surface` (an id, as an atom or a string), sorted.
  A journey whose purposes do not include `:docs`, or a pending one
  (`AshJourneys.Pending`), is never offered to a reader.
  """
  @spec for_surface(Lock.declared(), atom() | String.t()) :: [String.t()]
  def for_surface(declared, surface) do
    surface = to_string(surface)

    for {id, %{ir: ir}} <- Enum.sort(declared),
        Purpose.docs?(ir),
        not Pending.pending?(ir),
        surface in surfaces(ir),
        do: id
  end

  @doc "The surfaces a journey's IR opens, lands on or acts on, sorted."
  @spec surfaces(map()) :: [String.t()]
  def surfaces(ir) do
    %{opens: opens, lands_on: lands_on, acts_on: acts_on} = surface_refs(ir)
    Enum.sort(Enum.uniq(opens ++ lands_on ++ acts_on))
  end

  defp surface_refs(ir) do
    refs = for item <- body(ir), ref = surface_ref(item), ref != nil, do: ref

    Map.new([:opens, :lands_on, :acts_on], fn how ->
      {how, for({^how, surface} <- refs, uniq: true, do: surface) |> Enum.sort()}
    end)
  end

  defp surface_ref(%{"type" => "open", "surface" => surface}), do: {:opens, surface}

  defp surface_ref(%{"type" => "expect", "lands_on" => surface}) when surface != nil,
    do: {:lands_on, surface}

  defp surface_ref(%{"type" => "back", "to" => surface}), do: {:lands_on, surface}

  defp surface_ref(%{"type" => type, "surface" => surface})
       when type in @acts and surface != nil,
       do: {:acts_on, surface}

  defp surface_ref(_item), do: nil

  # What the journey does on the default app, whose surfaces the index names; steps
  # on another app (`"app"`) are on that app's surfaces.
  defp body(ir),
    do: for(step <- ir["steps"], not Map.has_key?(step, "app"), item <- step["body"], do: item)

  @doc """
  Whether `journey` is proven in `locale` under the project root `root`, by the
  approved run `lock` names (`AshJourneys.Lock.verify/6`, with its text check
  always on). The proof is read from that run's manifest. `opts`:
  `:manifest_opts`, the `AshA2ui.Manifest` options the surfaces render with.
  """
  @spec status(Path.t(), Lock.t(), journey(), String.t(), keyword()) :: status()
  def status(root, lock, journey, locale, opts \\ []) do
    case verify(root, lock, journey, locale, opts) do
      {:ok, _entry, manifest} -> {:proven, proof(manifest)}
      {:error, refusal, reasons} -> {:not_proven, refusal, reasons}
    end
  end

  defp verify(root, lock, %{ir: ir} = journey, locale, opts) do
    Lock.verify(root, lock, ir["id"], journey, locale, Keyword.take(opts, [:manifest_opts]))
  end

  defp proof(%Manifest{} = manifest) do
    %{
      commit: manifest.commit,
      run_id: manifest.run_id,
      browser: Map.take(manifest.browser, [:name, :version]),
      locale: manifest.locale
    }
  end

  @doc """
  `journey` in `locale` as a guide shows it (the `t:guide/0` type), under the
  project root `root`. Options are `status/5`'s.
  """
  @spec guide(Path.t(), Lock.t(), journey(), String.t(), keyword()) :: guide()
  def guide(root, lock, %{ir: ir} = journey, locale, opts \\ []) do
    base =
      Map.merge(declared(journey, locale), %{
        proof: nil,
        title: nil,
        goal: nil,
        outcome: nil,
        steps: nil
      })

    case verify(root, lock, journey, locale, opts) do
      {:ok, entry, %Manifest{texts: texts} = manifest} ->
        Map.merge(base, %{
          status: :proven,
          reasons: [],
          proof: proof(manifest),
          title: texts["title"],
          goal: texts["goal"],
          outcome: texts["outcome"],
          steps: Enum.map(ir["steps"], &step(&1, texts, entry))
        })

      {:error, refusal, reasons} ->
        Map.merge(base, %{status: refusal, reasons: reasons})
    end
  end

  @doc false
  # What a guide says from the declaration alone, whether or not a run proves it: the
  # fields `AshJourneys.JourneyGuide.Read` narrows by before it proves anything.
  @spec declared(journey(), String.t()) :: %{
          id: String.t(),
          kind: atom() | nil,
          locale: String.t(),
          surfaces: [String.t()]
        }
  def declared(%{ir: ir}, locale) do
    %{
      id: ir["id"],
      kind: ir["kind"] && String.to_existing_atom(ir["kind"]),
      locale: locale,
      surfaces: surfaces(ir)
    }
  end

  defp step(step, texts, entry) do
    name = step["name"]

    %{
      name: name,
      as: step["as"],
      surface: step["surface"],
      narration: narration(step, texts),
      figures:
        for %{"type" => "figure", "name" => figure} <- step["body"] do
          approved = Map.fetch!(entry.figures, Manifest.figure_key(name, figure))

          %{
            name: figure,
            digest: approved.file_sha256,
            width: approved.width,
            height: approved.height
          }
        end
    }
  end

  @doc false
  # A step's narration, in `t:step/0`'s shape, from `texts` keyed as a run records them.
  @spec narration(map(), %{String.t() => String.t()}) :: [map()]
  def narration(%{"name" => name, "narration" => narration}, texts) do
    narration
    |> Enum.with_index(1)
    |> Enum.map(fn {item, n} -> narration(item, texts, "#{name}.narration.#{n}", name) end)
  end

  defp narration(%{"type" => "say", "bindings" => bindings}, texts, key, step) do
    %{
      type: :say,
      text: Map.fetch!(texts, key),
      labels:
        Map.new(bindings, fn {name, _ref} -> {name, Map.fetch!(texts, "#{step}.ui.#{name}")} end)
    }
  end

  defp narration(%{"type" => "note", "kind" => kind}, texts, key, _step),
    do: %{type: :note, kind: String.to_existing_atom(kind), text: Map.fetch!(texts, key)}
end

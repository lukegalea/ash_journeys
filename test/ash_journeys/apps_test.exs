defmodule AshJourneys.AppsTest do
  @moduledoc """
  A journey module that walks more than one app: each app names its surfaces and
  its anchor provider, a step says which app it walks with `in:`, and a journey on
  the default app keeps the IR, and the hash, it had before apps existed.
  """

  use ExUnit.Case, async: false

  import Spark.Test

  alias AshJourneys.{Anchors, Info, Ir, Manifest, Probe}
  alias AshJourneys.Manifest.Step
  alias AshJourneys.Test.{AppJourneys, JourneySource, Offboarding}

  @golden Path.expand("../fixtures/ir_golden", __DIR__)
  @manifest "test/fixtures/dom_anchors/second.json"

  @two_apps """
  apps: [
      main: [surfaces: AshJourneys.Test.Surfaces],
      second: [
        surfaces: AshJourneys.Test.SecondSurfaces,
        anchors: {AshJourneys.Anchors.Dom, manifest: "#{@manifest}"}
      ]
    ],
    default_app: :main,
    probe: AshJourneys.Test.Probe
  """

  @on_main """
  step :find, as: :admin do
    open :people
    say "Open %{surface}.", surface: ui(:people)
    figure :list, frame: {:table, "people"}, highlight: {:row, :leaver}
  end
  """

  describe "a journey on the default app" do
    test "has, byte for byte, the IR it had before apps existed" do
      fixtures = %{
        "offboarding" => Offboarding,
        "team_journeys" => AshJourneys.Test.TeamJourneys,
        "process_journeys" => AshJourneys.Test.ProcessJourneys
      }

      files = File.ls!(@golden)
      assert length(files) == 4

      for file <- files do
        [prefix, id, "json"] = String.split(file, ".")
        module = Map.fetch!(fixtures, prefix)
        journey = Enum.find(Info.journeys(module), &(Atom.to_string(&1.name) == id))
        ir = Ir.build(journey)

        assert Ir.canonical_json(ir) == File.read!(Path.join(@golden, file)),
               "journey #{id}'s IR bytes changed"

        refute Enum.any?(ir["steps"], &Map.has_key?(&1, "app"))
      end
    end

    test "is the same journey with `surfaces:`, with `apps:`, and with `in:` the default app" do
      {single, []} = compile(@on_main)
      {apps, []} = compile(@on_main, apps: @two_apps)

      {explicit, []} =
        compile(String.replace(@on_main, "as: :admin do", "as: :admin, in: :main do"),
          apps: @two_apps
        )

      hash = Info.hash(single, :sample)
      assert Info.hash(apps, :sample) == hash
      assert Info.hash(explicit, :sample) == hash
      assert Info.ir(apps, :sample) == Info.ir(single, :sample)
    end

    test "a module with `surfaces:` has one app, drawn with A2UI" do
      assert %{default: app} = Info.apps(Offboarding)
      assert Info.default_app(Offboarding) == :default
      assert app.provider == Anchors.A2ui
      assert Info.surface_registry(Offboarding) == AshJourneys.Test.Surfaces
    end
  end

  describe "a journey that walks two apps" do
    test "records the app of each step that walks another app" do
      ir = Info.ir(AppJourneys, :edit_in_the_second_app)
      apps = Enum.map(ir["steps"], &{&1["name"], &1["app"]})
      assert apps == [{"find", nil}, {"edit", "second"}, {"listed", "second"}, {"seen", nil}]
    end

    test "keeps each persona on one surface per app" do
      ir = Info.ir(AppJourneys, :edit_in_the_second_app)
      surfaces = Enum.map(ir["steps"], &{&1["name"], &1["surface"]})

      assert surfaces == [
               {"find", "people"},
               {"edit", "item"},
               {"listed", "items"},
               {"seen", "people"}
             ]
    end

    test "names DOM anchors, awaits and requests in its IR" do
      ir = Info.ir(AppJourneys, :edit_in_the_second_app)
      [_find, edit, listed, seen] = ir["steps"]

      assert edit["body"] == [
               %{
                 "type" => "open",
                 "surface" => "item",
                 "bindings" => %{"item" => "item"}
               },
               %{
                 "type" => "fill",
                 "anchor" => "item.title",
                 "with" => "Renewed",
                 "surface" => "item"
               },
               %{
                 "type" => "select",
                 "anchor" => "item.status",
                 "option" => "done",
                 "surface" => "item"
               },
               %{"type" => "click", "anchor" => "item.save", "surface" => "item"},
               %{
                 "type" => "request",
                 "protocol" => "graphql",
                 "operation" => "UpdateItem",
                 "operation_type" => "mutation"
               },
               %{
                 "type" => "text",
                 "anchor" => "item.title",
                 "text" => "Renewed",
                 "surface" => "item"
               }
             ]

      assert [
               %{"type" => "open"},
               %{
                 "type" => "row",
                 "anchor" => "items.row",
                 "on" => "item",
                 "text" => ["Renewed"]
               },
               %{
                 "type" => "request",
                 "protocol" => "http",
                 "method" => "PATCH",
                 "route" => "/api/items/:id"
               }
             ] = listed["body"]

      assert [%{"type" => "await", "kind" => "item", "binding" => "item", "within" => 5000} | _] =
               seen["body"]

      assert ir |> Jason.encode!() |> Jason.decode!() == ir
    end

    test "reads its apps, its default app and its probe" do
      assert Info.default_app(AppJourneys) == :main
      assert Info.probe(AppJourneys) == AshJourneys.Test.Probe
      assert Info.surface_registry(AppJourneys, :second) == AshJourneys.Test.SecondSurfaces
      assert Info.surface_registry(AppJourneys, nil) == AshJourneys.Test.Surfaces
      assert Info.app(AppJourneys, :second).provider == Anchors.Dom
      assert Info.step_app(AppJourneys, %{"app" => "second"}) == :second
      assert Info.step_app(AppJourneys, %{}) == :main
    end
  end

  describe "verification" do
    test "a step of a kind its app does not support fails, naming the app" do
      {_module, [error]} =
        compile(
          """
          step :edit, as: :admin do
            open :people
            click "item.save"
            say "Edit."
          end
          """,
          apps: @two_apps
        )

      assert error.message =~ "app :main does not support :click steps"

      {_module, [error]} =
        compile(
          """
          step :edit, as: :admin, in: :second do
            open :item
            row_action "people.deactivate", on: :leaver
            say "Edit."
          end
          """,
          apps: @two_apps
        )

      assert error.message =~ "app :second does not support :row_action steps"
      assert error.message =~ "AshJourneys.Anchors.Dom supports"
    end

    test "an app the module does not declare fails" do
      {_module, [error]} =
        compile(
          """
          step :edit, as: :admin, in: :third do
            open :item
            say "Edit."
          end
          """,
          apps: @two_apps
        )

      assert error.message =~
               "walks app :third, which is not an app of this module ([:main, :second])"
    end

    test "an anchor the manifest does not declare, or one the step may not name, fails" do
      {_module, errors} =
        compile(
          """
          step :edit, as: :admin, in: :second do
            open :item
            click "item.delete"
            fill "item.save", with: "x"
            say "Edit."
          end
          """,
          apps: @two_apps
        )

      messages = Enum.map(errors, & &1.message)

      assert Enum.any?(
               messages,
               &(&1 =~ ~s(click "item.delete": surface :item has no anchor "item.delete"))
             )

      assert Enum.any?(messages, &(&1 =~ ~s(fill "item.save": the anchor is for click, not fill)))
    end

    test "a row anchor without a key attribute cannot match a record's row" do
      {_module, [error]} =
        compile(
          """
          step :list, as: :admin, in: :second do
            open :items
            expect row: {"items.list", on: :leaver}
            say "List."
          end
          """,
          apps: @two_apps
        )

      assert error.message =~ "declares no `key_attribute`"
    end

    test "a CSS selector is never an anchor, even in a pending journey" do
      for selector <- ["#save", ".btn-primary", "form > button", ~s(button[name="save"])] do
        {_module, errors} =
          compile(
            """
            step :edit, as: :admin, in: :second do
              open :item
              click #{inspect(selector)}
              say "Edit."
            end
            """,
            apps: @two_apps,
            pending: "needs the edit screen"
          )

        assert Enum.any?(errors, &(&1.message =~ "is not an anchor id")), selector
        assert Enum.any?(errors, &(&1.message =~ "never a CSS selector")), selector
      end
    end

    test "a pending journey's missing anchor is a blocker naming its app" do
      {module, []} =
        compile(
          """
          step :edit, as: :admin, in: :second do
            open :item
            click "item.archive"
            say "Edit."
          end
          """,
          apps: @two_apps,
          pending: "needs the archive button"
        )

      assert [blocker] = Info.blockers(module, :sample)

      assert Map.take(blocker, [:kind, :id, :surface, :step, :app]) ==
               %{kind: :anchor, id: "item.archive", surface: :item, step: :edit, app: :second}
    end

    test "a pending journey's blockers on the default app name no app" do
      {module, []} =
        compile(
          """
          step :find, as: :admin do
            open :archive
            say "Open the archive."
          end
          """,
          apps: @two_apps,
          pending: "needs the archive"
        )

      assert [blocker] = Info.blockers(module, :sample)
      refute Map.has_key?(blocker, :app)
    end

    test "an await needs a probe that answers its kind, and a bound record" do
      await = """
      step :seen, as: :admin do
        await visible: {:item, :nobody}, within: 1_000
        await visible: {:widget, :leaver}, within: 1_000
        open :people
        say "Wait."
      end
      """

      {_module, errors} = compile(await, apps: @two_apps)
      messages = Enum.map(errors, & &1.message)
      assert Enum.any?(messages, &(&1 =~ ":nobody is not bound by the world"))
      assert Enum.any?(messages, &(&1 =~ "does not answer for :widget"))

      {_module, errors} = compile(await)
      assert Enum.any?(errors, &(&1.message =~ "await needs a probe"))
    end

    test "an expect request names an operation or a route" do
      {_module, errors} =
        compile(
          """
          step :edit, as: :admin, in: :second do
            open :item
            expect request: [{:graphql, "update item", :mutation}, {:http, :get, "api/items?x=1"}]
            say "Edit."
          end
          """,
          apps: @two_apps
        )

      messages = Enum.map(errors, & &1.message)
      assert Enum.any?(messages, &(&1 =~ ~s("update item" is not a GraphQL operation name)))
      assert Enum.any?(messages, &(&1 =~ ~s("api/items?x=1" is not a route)))
    end

    test "an expect row names the bound record whose row it expects" do
      {_module, [error]} =
        compile(
          """
          step :list, as: :admin, in: :second do
            open :items
            expect row: {"items.row", text: ["x"]}
            say "List."
          end
          """,
          apps: @two_apps
        )

      assert error.message =~ "needs `on: binding`"
    end
  end

  describe "the DOM provider" do
    test "reads the manifest when the module compiles, and recompiles it when edited" do
      app = Info.app(AppJourneys, :second)
      assert Anchors.Dom.external_resources(app.state) == [Path.expand(@manifest)]
      assert Path.expand(@manifest) in AppJourneys.__info__(:attributes)[:external_resource]
    end

    test "finds an anchor by test id, or by role and its name in a locale" do
      app = Info.app(AppJourneys, :second)

      assert Anchors.Dom.locator(app.state, :item, "item.title", :en) ==
               {:ok, %{testid: "item-title"}}

      # The translate callback first, then the manifest's names.
      assert Anchors.Dom.locator(app.state, :item, "item.save", :fr) ==
               {:ok, %{role: "button", name: "Sauvegarder"}}

      assert Anchors.Dom.locator(app.state, :item, "item.save", :en) ==
               {:ok, %{role: "button", name: "Save"}}

      # A global anchor is on every surface.
      assert {:ok, %{role: "link", name: "Éléments"}} =
               Anchors.Dom.locator(app.state, :items, "nav.items", :fr)

      assert Anchors.Dom.locator(app.state, :items, "items.row", :en) ==
               {:ok, %{testid: "item-row", key_attribute: "data-key"}}

      assert {:error, message} = Anchors.Dom.locator(app.state, :item, "item.heading", :fr)
      assert message =~ ~s(has no accessible name in "fr")
      assert {:error, _} = Anchors.Dom.locator(app.state, :items, "item.title", :en)
    end

    test "refuses a manifest that does not match its format, saying every problem" do
      path =
        Path.join(System.tmp_dir!(), "dom-anchors-#{System.unique_integer([:positive])}.json")

      File.write!(
        path,
        Jason.encode!(%{
          "format" => 1,
          "anchors" => [
            %{"id" => "a", "testid" => "a", "role" => "button"},
            %{"id" => "#b", "testid" => "b", "steps" => ["hover"]},
            %{"id" => "c", "testid" => "c", "colour" => "red"}
          ],
          "surfaces" => %{"item" => %{"anchors" => [%{"id" => "a", "testid" => "x"}]}}
        })
      )

      assert {:error, message} = Anchors.Dom.init([manifest: path], %{app: :second, module: nil})
      assert message =~ "anchors[0]: has exactly one of `testid` and `role`"
      assert message =~ "anchors[1].id: is a string"
      assert message =~ ~s(anchors[1].steps: ["hover"] are not among)
      assert message =~ "anchors[2].colour: is not a key of an anchor"

      assert {:error, message} = Anchors.Dom.init([], %{app: :second, module: nil})
      assert message =~ "needs `manifest:`"

      assert {:error, message} =
               Anchors.Dom.init([manifest: "nowhere.json"], %{app: :second, module: nil})

      assert message =~ "cannot read manifest nowhere.json"
      File.rm!(path)
    end

    test "a manifest that does not read fails the module's compilation, naming the app" do
      module = JourneySource.fresh(__MODULE__)

      source =
        JourneySource.module(module, JourneySource.journey(@on_main),
          apps: """
          apps: [
              main: [surfaces: AshJourneys.Test.Surfaces],
              second: [
                surfaces: AshJourneys.Test.SecondSurfaces,
                anchors: {AshJourneys.Anchors.Dom, manifest: "nowhere.json"}
              ]
            ]
          """
        )

      error = assert_raise ArgumentError, fn -> JourneySource.compile(source) end
      assert error.message =~ "app :second: AshJourneys.Anchors.Dom: cannot read manifest"
    end

    test "the fixture manifest is valid against the published JSON schema" do
      schema = Anchors.Dom.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
      data = @manifest |> File.read!() |> Jason.decode!()
      assert {:ok, _} = JSV.validate(data, schema)

      css = put_in(data, ["anchors", Access.at(0), "id"], "#nav")
      assert {:error, _} = JSV.validate(css, schema)
    end
  end

  describe "scoped DOM anchors" do
    @scoped "test/fixtures/dom_anchors/scoped.json"

    @scoped_apps """
    apps: [
        main: [surfaces: AshJourneys.Test.Surfaces],
        second: [
          surfaces: AshJourneys.Test.SecondSurfaces,
          anchors: {AshJourneys.Anchors.Dom, manifest: "#{@scoped}"}
        ]
      ],
      default_app: :main
    """

    defp scoped_state do
      {:ok, state} = Anchors.Dom.init([manifest: @scoped], %{app: :second, module: nil})
      state
    end

    defp refusal(manifest) do
      path =
        Path.join(System.tmp_dir!(), "dom-anchors-#{System.unique_integer([:positive])}.json")

      File.write!(path, Jason.encode!(manifest))

      try do
        Anchors.Dom.init([manifest: path], %{app: :second, module: nil})
      after
        File.rm!(path)
      end
    end

    test "an anchor is found inside its scope; a shared id is named with its scope" do
      state = scoped_state()

      assert Anchors.Dom.locator(state, :item, "item-notes/clear-all", :en) ==
               {:ok, %{testid: "clear-all", scope: ["item-notes"]}}

      # A chain, named by its innermost scope or by all of it.
      for name <- ["item-tags/clear-all", "item-page/item-tags/clear-all"] do
        assert Anchors.Dom.locator(state, :item, name, :en) ==
                 {:ok, %{testid: "clear-all", scope: ["item-page", "item-tags"]}}
      end

      # A scoped anchor no other shares the id of is named alone.
      assert Anchors.Dom.locator(state, :item, "section.save", :en) ==
               {:ok, %{role: "button", name: "Save", scope: ["item-notes"]}}

      assert Anchors.Dom.locator(state, :item, "item.title", :en) ==
               {:ok, %{testid: "item-title"}}

      assert Anchors.Dom.anchor_ids(state, :item) == [
               "item-notes/clear-all",
               "item-page/item-tags/clear-all",
               "item.title",
               "nav.items",
               "section.save"
             ]
    end

    test "a shared id named alone is never the first of its anchors" do
      state = scoped_state()

      assert {:error, message} = Anchors.Dom.locator(state, :item, "clear-all", :en)

      assert message =~
               ~s("clear-all" names 2 anchors of surface :item in #{@scoped}; name one with its ) <>
                 ~s(scope: "item-notes/clear-all", "item-page/item-tags/clear-all")

      assert Anchors.Dom.resolve(state, :item, "clear-all") ==
               {:error, {:ambiguous, ["item-notes/clear-all", "item-page/item-tags/clear-all"]}}

      assert Anchors.Dom.anchor(state, :item, "clear-all") == nil

      # A scope no anchor of the id has is no anchor.
      assert {:error, message} = Anchors.Dom.locator(state, :item, "item-history/clear-all", :en)
      assert message =~ ~s(no anchor "item-history/clear-all" on surface :item)
    end

    test "a format 1 manifest is still read, and its anchors have no scope" do
      app = Info.app(AppJourneys, :second)
      assert (@manifest |> File.read!() |> Jason.decode!())["format"] == 1

      assert {:ok, locator} = Anchors.Dom.locator(app.state, :item, "item.title", :en)
      assert locator == %{testid: "item-title"}
      assert Anchors.Dom.anchor(app.state, :item, "item.title")["scope"] == []
    end

    test "refuses a scope in format 1, one that is not test ids, and scopes that overlap" do
      anchor = &Map.merge(%{"id" => "x", "testid" => "x"}, &1)

      assert {:error, message} =
               refusal(%{"format" => 1, "anchors" => [anchor.(%{"scope" => "a"})]})

      assert message =~ "anchors[0].scope: needs format 2 of the manifest"

      assert {:error, message} =
               refusal(%{
                 "format" => 2,
                 "anchors" => [
                   anchor.(%{"scope" => []}),
                   anchor.(%{"id" => "y", "scope" => "#a"})
                 ]
               })

      assert message =~ "anchors[0].scope: is a test id, or a non-empty list of them"
      assert message =~ "anchors[1].scope: is a test id"

      assert {:error, message} = refusal(%{"format" => 3, "anchors" => []})
      assert message =~ "format: is 1 or 2, got 3"

      # A shared id with no scope, or a scope within another's, is found by both locators.
      assert {:error, message} =
               refusal(%{"format" => 2, "anchors" => [anchor.(%{}), anchor.(%{"scope" => "a"})]})

      assert message =~
               ~s(anchors: the anchors "x" with no scope and in a overlap: one's locator also ) <>
                 "finds the other's element"

      assert {:error, message} =
               refusal(%{
                 "format" => 2,
                 "anchors" => [anchor.(%{"scope" => "b"}), anchor.(%{"scope" => ["a", "c", "b"]})]
               })

      assert message =~ ~s(the anchors "x" in a/c/b and in b overlap)

      assert {:error, message} =
               refusal(%{
                 "format" => 2,
                 "anchors" => [anchor.(%{"scope" => "a"}), anchor.(%{"scope" => "a"})]
               })

      assert message =~ ~s(anchors[1]: anchor "x" is declared more than once)

      # A surface's anchor against a global one: the same scope is the same anchor.
      assert {:error, message} =
               refusal(%{
                 "format" => 2,
                 "anchors" => [anchor.(%{"scope" => "a"})],
                 "surfaces" => %{"item" => %{"anchors" => [anchor.(%{"scope" => "a"})]}}
               })

      assert message =~ ~s(surfaces.item.anchors: "x" is also a global anchor)

      assert {:error, message} =
               refusal(%{
                 "format" => 2,
                 "anchors" => [anchor.(%{})],
                 "surfaces" => %{"item" => %{"anchors" => [anchor.(%{"scope" => "a"})]}}
               })

      assert message =~ ~s(surfaces.item.anchors: the anchors "x" in a and with no scope overlap)

      # Scopes neither of which is within the other tell their anchors apart.
      assert {:ok, _state} =
               refusal(%{
                 "format" => 2,
                 "anchors" => [
                   anchor.(%{"scope" => ["a", "b"]}),
                   anchor.(%{"scope" => ["a", "c"]})
                 ],
                 "surfaces" => %{"item" => %{"anchors" => [anchor.(%{"scope" => "d"})]}}
               })
    end

    test "a journey names a shared id with its scope; named alone, it fails listing the names" do
      {module, []} =
        compile(
          """
          step :clear, as: :admin, in: :second do
            open :item
            click "item-notes/clear-all"
            click "item-tags/clear-all"
            say "Clear both."
          end
          """,
          apps: @scoped_apps
        )

      # The IR records the name as the journey wrote it.
      [clear] = Info.ir(module, :sample)["steps"]

      assert [
               %{"type" => "open"},
               %{"type" => "click", "anchor" => "item-notes/clear-all", "surface" => "item"},
               %{"type" => "click", "anchor" => "item-tags/clear-all", "surface" => "item"}
             ] = clear["body"]

      {_module, [error]} =
        compile(
          """
          step :clear, as: :admin, in: :second do
            open :item
            click "clear-all"
            say "Clear."
          end
          """,
          apps: @scoped_apps
        )

      assert error.message =~
               ~s(click "clear-all" names 2 anchors of surface :item in #{@scoped}; name one ) <>
                 ~s(with its scope: "item-notes/clear-all", "item-page/item-tags/clear-all")

      {_module, [error]} =
        compile(
          """
          step :clear, as: :admin, in: :second do
            open :item
            click "item-history/clear-all"
            say "Clear."
          end
          """,
          apps: @scoped_apps
        )

      assert error.message =~ ~s(surface :item has no anchor "item-history/clear-all")

      # A scoped name is still never a CSS selector.
      {_module, [error | _]} =
        compile(
          """
          step :clear, as: :admin, in: :second do
            open :item
            click "item-notes > clear-all"
            say "Clear."
          end
          """,
          apps: @scoped_apps
        )

      assert error.message =~ "is not an anchor id"
    end

    test "the scoped fixture is valid against the published schema, which keeps scopes to format 2" do
      schema = Anchors.Dom.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
      data = @scoped |> File.read!() |> Jason.decode!()
      assert {:ok, _} = JSV.validate(data, schema)

      as_format_1 = Map.put(data, "format", 1)
      assert {:error, _} = JSV.validate(as_format_1, schema)

      empty_scope = put_in(data, ["surfaces", "item", "anchors", Access.at(1), "scope"], [])
      assert {:error, _} = JSV.validate(empty_scope, schema)

      css_scope = put_in(data, ["surfaces", "item", "anchors", Access.at(1), "scope"], "#notes")
      assert {:error, _} = JSV.validate(css_scope, schema)

      assert {:error, _} = JSV.validate(Map.put(data, "format", 3), schema)
    end
  end

  describe "a probe" do
    test "answers at once when the record is visible, measured" do
      Process.put(:probe_answers, [:visible])

      assert {:ok, %{waited_ms: 0, attempts: 1}} =
               Probe.await(
                 AshJourneys.Test.Probe,
                 :main,
                 :item,
                 :lamp,
                 1_000,
                 %{},
                 clock() ++ sleep()
               )
    end

    test "is asked again, backing off, until the record is visible" do
      Process.put(:probe_answers, [{:pending, :queued}, {:pending, :projected}, :visible])

      assert {:ok, %{attempts: 3}} =
               Probe.await(
                 AshJourneys.Test.Probe,
                 :main,
                 :item,
                 :lamp,
                 1_000,
                 %{},
                 clock() ++ sleep()
               )

      assert_received {:slept, 10}
      assert_received {:slept, 20}
    end

    test "times out, saying where the record stalled, never passing" do
      Process.put(:probe_answers, [{:pending, :queued}])

      assert {:timeout, %{stalled_at: :queued, waited_ms: waited}} =
               Probe.await(
                 AshJourneys.Test.Probe,
                 :main,
                 :item,
                 :lamp,
                 100,
                 %{},
                 clock() ++ sleep()
               )

      assert waited >= 100
    end
  end

  describe "a run manifest" do
    test "records each await and request of a step, and its HAR file" do
      step = %Step{
        name: "edit",
        actor: "admin",
        status: :passed,
        cursor: %{from: 0, to: 1},
        awaits: [
          %{
            "node" => 0,
            "kind" => "item",
            "binding" => "item",
            "app" => "main",
            "status" => "visible",
            "within" => 5000,
            "waited_ms" => 12,
            "attempts" => 2
          }
        ],
        requests: [
          %{
            "app" => "second",
            "method" => "POST",
            "route" => "/graphql",
            "operation" => "UpdateItem",
            "operation_type" => "mutation",
            "status" => 200,
            "duration_ms" => 4.5,
            "source" => "network",
            "node" => 1
          }
        ]
      }

      manifest = %Manifest{
        run_id: "r1",
        commit: "abc",
        journey: "edit_in_the_second_app",
        version: 1,
        declaration_hash: String.duplicate("a", 64),
        locale: "en",
        environment: :test,
        browser: %{name: "chromium", version: "1", executable: "/bin/chromium"},
        status: :passed,
        steps: [step],
        har: %{file: "requests.har", sha256: String.duplicate("b", 64)}
      }

      json = Manifest.to_json(manifest)
      assert json["har"] == %{"file" => "requests.har", "sha256" => String.duplicate("b", 64)}
      assert {:ok, read} = Manifest.from_json(json)
      assert read == manifest

      bad = put_in(json, ["steps", Access.at(0), "requests", Access.at(0), "source"], "guess")
      assert {:error, [problem]} = Manifest.from_json(bad)
      assert problem =~ "requests[0].source"
    end

    test "a request records the trace it was sent with and the server span found for it" do
      trace = "4bf92f3577b34da6a3ce929d0e0e4736"
      server = %{"trace_id" => trace, "span_id" => "00f067aa0ba902b7"}

      request = %{
        "app" => "second",
        "method" => "POST",
        "route" => "/graphql",
        "source" => "network",
        "trace_id" => trace,
        "server" => server
      }

      step = %Step{
        name: "edit",
        actor: "admin",
        status: :passed,
        cursor: %{from: 0, to: 1},
        requests: [request]
      }

      manifest = %Manifest{
        run_id: "r1",
        commit: "abc",
        journey: "edit_in_the_second_app",
        version: 1,
        declaration_hash: String.duplicate("a", 64),
        locale: "en",
        environment: :test,
        browser: %{name: "chromium", version: "1", executable: "/bin/chromium"},
        status: :passed,
        steps: [step]
      }

      json = Manifest.to_json(manifest)
      assert {:ok, read} = Manifest.from_json(json)
      assert read == manifest
      assert [%{"server" => ^server, "trace_id" => ^trace}] = hd(read.steps).requests

      at = ["steps", Access.at(0), "requests", Access.at(0)]

      for {key, value, where} <- [
            {"trace_id", String.duplicate("0", 32), "trace_id"},
            {"trace_id", "4BF92F3577B34DA6A3CE929D0E0E4736", "trace_id"},
            {"server", %{"trace_id" => trace}, "server"},
            {"server", %{"trace_id" => trace, "span_id" => "short"}, "server.span_id"},
            {"server", Map.put(server, "kind", "server"), "server"}
          ] do
        bad = put_in(json, at ++ [key], value)
        assert {:error, [problem]} = Manifest.from_json(bad), inspect({key, value})
        assert problem =~ "requests[0].#{where}"
      end
    end

    test "approval asks for each await and each expected request to be recorded" do
      ir = Info.ir(AppJourneys, :edit_in_the_second_app)
      [_find, edit, _listed, seen] = ir["steps"]
      step = %Step{name: "edit", actor: "admin", status: :passed, cursor: %{from: 0, to: 1}}

      assert [problem] = AshJourneys.Approval.step_problems(step, edit, :none)
      assert problem =~ "expects GraphQL mutation UpdateItem but recorded no such request"

      matched = %{
        step
        | requests: [
            %{
              "app" => "second",
              "method" => "POST",
              "route" => "/graphql",
              "source" => "page",
              "status" => 200,
              "node" => 4
            }
          ]
      }

      assert AshJourneys.Approval.step_problems(matched, edit, :none) == []

      waited = %{step | name: "seen"}
      assert [problem] = AshJourneys.Approval.step_problems(waited, seen, :none)
      assert problem =~ "awaits item item but recorded no measurement of it"

      timed_out = %{
        waited
        | awaits: [
            %{
              "node" => 0,
              "kind" => "item",
              "binding" => "item",
              "app" => "main",
              "status" => "timeout",
              "within" => 5000,
              "waited_ms" => 5003,
              "attempts" => 30,
              "stalled_at" => "queued"
            }
          ]
      }

      assert [problem] = AshJourneys.Approval.step_problems(timed_out, seen, :none)
      assert problem =~ "it ended timeout (stalled at queued)"
    end

    test "approval reads each expected request's answer: none seen, or 400 or more, never measures it" do
      ir = Info.ir(AppJourneys, :edit_in_the_second_app)
      [_find, edit, _listed, _seen] = ir["steps"]
      step = %Step{name: "edit", actor: "admin", status: :passed, cursor: %{from: 0, to: 1}}

      request = %{
        "app" => "second",
        "method" => "POST",
        "route" => "/graphql",
        "source" => "page",
        "node" => 4
      }

      # The runner says the step passed; the manifest records what the browser saw.
      unanswered = %{step | requests: [request]}
      assert [problem] = AshJourneys.Approval.step_problems(unanswered, edit, :none)
      assert problem =~ "expects GraphQL mutation UpdateItem but no answer to it was recorded"

      refused = %{step | requests: [Map.put(request, "status", 500)]}
      assert [problem] = AshJourneys.Approval.step_problems(refused, edit, :none)
      assert problem =~ "expects GraphQL mutation UpdateItem but it was answered 500"

      # An answered request at the node does not outweigh a refused one there.
      retried = %{
        step
        | requests: [Map.put(request, "status", 502), Map.put(request, "status", 200)]
      }

      assert [problem] = AshJourneys.Approval.step_problems(retried, edit, :none)
      assert problem =~ "it was answered 502"

      answered = %{step | requests: [Map.put(request, "status", 204)]}
      assert AshJourneys.Approval.step_problems(answered, edit, :none) == []
    end
  end

  defp clock do
    Process.put(:probe_clock, 0)
    [clock: fn -> Process.get(:probe_clock) end]
  end

  defp sleep do
    [
      sleep: fn ms ->
        send(self(), {:slept, ms})
        Process.put(:probe_clock, Process.get(:probe_clock) + ms)
      end
    ]
  end

  # Compiles journey `:sample` (personas :admin and :leaver, binding :leaver) with
  # `steps`, under `apps:` when given, `pending:` when given. {module, errors}.
  defp compile(steps, opts \\ []) do
    module = JourneySource.fresh(__MODULE__)

    header =
      case opts[:pending] do
        nil -> nil
        reason -> pending_header(reason)
      end

    journey =
      if header,
        do: JourneySource.journey(steps, header: header),
        else: JourneySource.journey(steps)

    source = JourneySource.module(module, journey, Keyword.take(opts, [:apps]))

    errors =
      case dsl_errors(do: JourneySource.compile(source)) do
        [{^module, errors}] -> errors
        [] -> []
      end

    {module, errors}
  end

  defp pending_header(reason) do
    """
    version 1
    kind :how_to
    pending #{inspect(reason)}
    title "A sample"
    goal "It is done."
    outcome "It is done."
    locales [:en]
    persona :admin, :tenant_admin
    persona :leaver, :member
    world bind: [leaver: {:user, :leaver}]
    """
  end
end

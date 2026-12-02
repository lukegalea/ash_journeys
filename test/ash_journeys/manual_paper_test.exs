defmodule AshJourneys.ManualPaperTest do
  @moduledoc """
  A manual as a PDF: rendered by ash_paper, read back, compared with what the
  declaration resolves to, and locked; `check/4` names every difference.
  """

  use ExUnit.Case, async: false

  alias AshJourneys.{Approval, Export, Json, Lock, Manual, Raster}
  alias AshJourneys.Manual.Lock, as: ManualLock
  alias AshJourneys.Manual.Paper
  alias AshJourneys.Test.{PaperTheme, Runs}
  alias AshPaper.{Render, Verify}

  @revoke "revoke_a_leavers_access"
  @team "create_and_rename_a_team"
  @units [{@revoke, "en"}, {@revoke, "fr"}, {@team, "en"}, {@team, "fr"}]
  # The team journey names sections and a primary action, which the admin catalog draws.
  @manifest_opts [catalog: :admin_v1]

  setup context do
    declared = Runs.declared([AshJourneys.Test.Offboarding, AshJourneys.Test.TeamJourneys])
    {:ok, manuals} = Manual.declared([AshJourneys.Test.Manuals])
    root = Runs.root(context)
    approve!(root, declared, "ci-1")
    opts = [theme: PaperTheme.theme("carlito"), manifest_opts: @manifest_opts]

    %{
      root: root,
      declared: declared,
      manuals: manuals,
      manual: manuals["administrators"],
      opts: opts
    }
  end

  # Approves every unit from run `run`: each figure of a journey a shade of
  # `colour` of its own, and its first with a pixel in the capture's mask colour,
  # so what is published is not the approved file.
  defp approve!(root, declared, run, colour \\ <<20, 40, 60, 255>>) do
    <<r, g, b, a>> = colour
    {mr, mg, mb} = Export.capture_mask_color()

    for {id, locale} <- @units do
      rasters =
        for {key, i} <- Enum.with_index(Runs.figure_keys(declared, id)), into: %{} do
          mask = if i == 0, do: [{0, 0, <<mr, mg, mb, 255>>}], else: []
          {key, Runs.raster(40, 30, mask, <<r, g + 30 * i, b, a>>)}
        end

      Runs.write!(root, declared, run, id, locale,
        rasters: rasters,
        manifest_opts: @manifest_opts
      )
    end

    assert {:ok, _report} =
             Approval.approve(root, run, declared, ci: Runs.ci(), manifest_opts: @manifest_opts)
  end

  defp built(%{root: root, declared: declared, manual: manual, opts: opts}, locale) do
    {:ok, content} = Manual.content(root, declared, manual, locale, opts)
    {:ok, payload} = Paper.payload(content, declared, manual)
    {:ok, rendered} = Paper.render(payload, Paper.figures(content), opts[:theme], "manual")
    {payload, rendered, content}
  end

  defp bound, do: Keyword.take(Paper.limits(), [:max_figure_pixels])

  # The manual rendered under its own layout with `from` replaced by `to`: a layout that prints
  # the same payload otherwise than the manual's does.
  defp edited(payload, content, opts, from, to) do
    %{key: key, version: version, source: source} = AshPaper.Layout.of(Paper.Layout)
    assert String.contains?(source, from)
    layout = AshPaper.Layout.compile!(key, version, String.replace(source, from, to))
    figures = [figures: Paper.figures(content)]

    {:ok, rendered} =
      Render.render(layout, opts[:theme], payload, [], figures ++ Paper.limits())

    rendered
  end

  defp cell(payload, journey, row, column) do
    section = Enum.at(payload.sections, journey)
    Enum.at(section["tables"]["steps"], row)[column]
  end

  describe "make/5" do
    test "a two-journey manual renders in English and French, reads back, and is what its journeys declare",
         %{root: root, declared: declared, manual: manual, opts: opts} = context do
      for locale <- ["en", "fr"] do
        assert {:ok, made} = Paper.make(root, declared, manual, locale, opts)
        assert made.id == "administrators" and made.locale == locale
        assert binary_part(made.bytes, 0, 5) == "%PDF-"

        {payload, rendered, _content} = built(context, locale)
        assert rendered.bytes == made.bytes

        assert %{status: :passed} =
                 Verify.read_back(
                   rendered.bytes,
                   rendered.marks,
                   payload,
                   [],
                   opts[:theme],
                   bound()
                 )

        {:ok, blocks} = Verify.blocks(rendered.bytes, rendered.marks, opts[:theme])
        assert Paper.declaration_problems(blocks, declared, manual, locale, opts) == []
      end
    end

    test "each step is a row: its number, who, and what to do with each label strong and its notes after",
         context do
      {payload, rendered, _content} = built(context, "en")
      assert [revoke, team] = payload.sections
      assert revoke["heading"] == "Revoke a leaver's access"
      assert team["heading"] == "Create and rename a team"
      assert revoke["fields"]["goal"] == "Their sign-in stops working."

      assert revoke["fields"]["proof"] ==
               "Every step passed on its first attempt in run ci-1, at commit #{binary_part(Runs.commit(), 0, 12)}."

      assert revoke["labels"]["steps.what_to_do"] == "What to do"

      assert cell(payload, 0, 2, "step") == "3"
      assert cell(payload, 0, 2, "who") == "Administrator"

      assert cell(payload, 0, 2, "what_to_do") == [
               %{"text" => "Choose ", "strong" => false},
               %{"text" => "Deactivate", "strong" => true},
               %{"text" => ".", "strong" => false},
               %{"text" => " ", "strong" => false},
               %{"text" => "Warning.", "strong" => true},
               %{
                 "text" => " The next thing they do in the app sends them to sign in.",
                 "strong" => false
               }
             ]

      {:ok, blocks} = Verify.blocks(rendered.bytes, rendered.marks, context.opts[:theme])

      assert blocks.blocks["cell:journeys/0/steps/2/what_to_do"].text ==
               "Choose Deactivate. Warning. The next thing they do in the app sends them to sign in."

      # A say with three labels, one of them inside the sentence.
      assert Enum.filter(cell(payload, 1, 0, "what_to_do"), & &1["strong"]) |> length() == 3
    end

    test "in French the table, the labels, the notes and the proof line are French", context do
      {payload, _rendered, _content} = built(context, "fr")
      [revoke, _team] = payload.sections

      assert revoke["labels"]["steps.step"] == "Étape"
      assert revoke["labels"]["steps.who"] == "Qui"
      assert revoke["labels"]["steps.what_to_do"] == "Que faire"
      assert cell(payload, 0, 0, "who") == "La personne qui part"
      assert revoke["fields"]["proof"] =~ "Chaque étape a réussi du premier coup"
      assert %{"text" => "Attention.", "strong" => true} in cell(payload, 0, 2, "what_to_do")
    end

    test "a manual with an unproven journey is refused before anything renders", %{
      root: root,
      declared: declared,
      manual: manual,
      opts: opts
    } do
      File.rm_rf!(Lock.approved_dir(root, "fr", @team))
      assert {:error, problems} = Paper.make(root, declared, manual, "fr", opts)
      assert Enum.any?(problems, &(&1 =~ "#{@team} (fr) is altered"))
    end
  end

  describe "the gate" do
    test "a payload cell altered after it was built fails the declaration comparison, naming journey, step and locale",
         %{declared: declared, manual: manual, opts: opts} = context do
      {payload, _rendered, content} = built(context, "fr")

      altered =
        update_in(payload.sections, fn [revoke | rest] ->
          rows = revoke["tables"]["steps"]
          row = Enum.at(rows, 2)
          row = %{row | "what_to_do" => [%{"text" => "Choisissez Supprimer.", "strong" => false}]}
          [put_in(revoke["tables"]["steps"], List.replace_at(rows, 2, row)) | rest]
        end)

      {:ok, rendered} =
        Paper.render(altered, Paper.figures(content), opts[:theme], "manual")

      # ash_paper's read-back passes: the PDF says what its payload says.
      assert %{status: :passed} =
               Verify.read_back(
                 rendered.bytes,
                 rendered.marks,
                 altered,
                 [],
                 opts[:theme],
                 bound()
               )

      assert {:error, [problem]} =
               Paper.gate(rendered, altered, opts[:theme], declared, manual, opts)

      assert problem =~
               ~s|manual administrators (fr): revoke_a_leavers_access, step deactivate: what_to_do reads "Choisissez Supprimer."|
    end

    test "a swapped persona and a dropped step are named",
         %{
           declared: declared,
           manual: manual,
           opts: opts
         } = context do
      {payload, _rendered, content} = built(context, "en")

      altered =
        update_in(payload.sections, fn [revoke | rest] ->
          rows = revoke["tables"]["steps"]
          rows = List.update_at(rows, 0, &%{&1 | "who" => "Administrator"})
          [put_in(revoke["tables"]["steps"], Enum.drop(rows, -1)) | rest]
        end)

      {:ok, rendered} =
        Paper.render(altered, Paper.figures(content), opts[:theme], "manual")

      assert {:error, problems} =
               Paper.gate(rendered, altered, opts[:theme], declared, manual, opts)

      assert "manual administrators (en): revoke_a_leavers_access, step leaver_is_signed_in: who reads \"Administrator\"; the declaration says \"The person leaving\"" in problems

      assert Enum.any?(
               problems,
               &(&1 =~
                   "revoke_a_leavers_access, step their_session_is_dead: step is not in the PDF")
             )
    end

    test "a read-back that fails or is unmeasured does not pass the gate",
         %{
           declared: declared,
           manual: manual,
           opts: opts
         } = context do
      {payload, rendered, _content} = built(context, "en")

      # The PDF no longer says what the payload says: read-back fails.
      other =
        update_in(payload.sections, fn [revoke | rest] ->
          [put_in(revoke["fields"]["goal"], "Something else entirely.") | rest]
        end)

      assert {:error, ["manual administrators (en): read-back is failed, not passed" | _]} =
               Paper.gate(rendered, other, opts[:theme], declared, manual, opts)

      # Without the cells' end marks no cell can be read: read-back is unmeasured.
      unmarked = %{
        rendered
        | marks:
            Enum.reject(
              rendered.marks,
              &match?(%{"value" => %{"kind" => "cell", "edge" => "end"}}, &1)
            )
      }

      assert {:error, ["manual administrators (en): read-back is unmeasured, not passed" | _]} =
               Paper.gate(unmarked, payload, opts[:theme], declared, manual, opts)
    end
  end

  describe "figures" do
    test "each step's figures print after its row as published, and every one reads back by its pixels",
         %{opts: opts} = context do
      {payload, rendered, content} = built(context, "en")
      [revoke, team] = payload.sections

      assert Enum.map(revoke["figures"], & &1["key"]) == ["2-people", "3-deactivated"]
      assert Enum.map(team["figures"], & &1["key"]) == ["1-basics", "2-found"]

      for {journey, section} <- Enum.zip(content.journeys, payload.sections),
          {step, n} <- Enum.with_index(journey.steps, 1),
          figure <- step.figures do
        printed = Enum.find(section["figures"], &(&1["key"] == "#{n}-#{figure.name}"))
        assert printed["digest"] == Json.sha256(figure.bytes)
        assert {:ok, printed["raster"]} == AshPaper.Raster.hash(figure.bytes)
        assert printed["alt"] == hd(step.narration).text
      end

      # The first figure has a masked pixel: the PDF prints the bytes the site
      # publishes, not the approved file.
      people = content.journeys |> hd() |> Map.fetch!(:steps) |> Enum.at(1)
      [%{digest: approved, bytes: published}] = people.figures
      assert Json.sha256(published) != approved

      assert %{status: :passed, problems: []} =
               Verify.read_back(
                 rendered.bytes,
                 rendered.marks,
                 payload,
                 [],
                 opts[:theme],
                 bound()
               )

      assert %{status: :unmeasured, problems: [{:unmeasured, :max_figure_pixels, :not_given}]} =
               Verify.read_back(rendered.bytes, rendered.marks, payload, [], opts[:theme])

      # Every figure is checked: a raster that is not the printed pixels fails, naming it.
      for {section, i} <- Enum.with_index(payload.sections),
          %{"key" => key} <- section["figures"] do
        other =
          update_in(payload.sections, fn sections ->
            List.update_at(sections, i, fn s ->
              Map.update!(s, "figures", fn figures ->
                Enum.map(figures, fn
                  %{"key" => ^key} = f -> %{f | "raster" => String.duplicate("0", 64)}
                  f -> f
                end)
              end)
            end)
          end)

        assert %{status: :failed, problems: [{:mismatch, :figure, problem}]} =
                 Verify.read_back(
                   rendered.bytes,
                   rendered.marks,
                   other,
                   [],
                   opts[:theme],
                   bound()
                 )

        assert problem == "journeys/#{i}/#{key}"
      end

      {:ok, blocks} = Verify.blocks(rendered.bytes, rendered.marks, opts[:theme])

      assert Enum.filter(
               blocks.order,
               &(String.starts_with?(&1, "row:journeys/0/") or
                   String.starts_with?(&1, "figure:journeys/0/"))
             ) == [
               "row:journeys/0/steps/0",
               "row:journeys/0/steps/1",
               "figure:journeys/0/2-people",
               "row:journeys/0/steps/2",
               "figure:journeys/0/3-deactivated",
               "row:journeys/0/steps/3"
             ]
    end

    test "a figure printed after another step's row fails the declaration comparison, naming both steps",
         %{declared: declared, manual: manual, opts: opts} = context do
      {payload, _rendered, content} = built(context, "en")

      moved =
        update_in(payload.sections, fn [revoke | rest] ->
          figures =
            Enum.map(revoke["figures"], fn
              %{"key" => "3-deactivated"} = f -> %{f | "key" => "2-deactivated"}
              f -> f
            end)

          [%{revoke | "figures" => figures} | rest]
        end)

      {:ok, rendered} = Paper.render(moved, Paper.figures(content), opts[:theme], "manual")

      assert %{status: :passed} =
               Verify.read_back(rendered.bytes, rendered.marks, moved, [], opts[:theme], bound())

      assert {:error, problems} =
               Paper.gate(rendered, moved, opts[:theme], declared, manual, opts)

      assert problems == [
               ~s|manual administrators (en): revoke_a_leavers_access, step find_the_person: the figures after its row are ["2-people", "2-deactivated"]; the declaration says ["2-people"]|,
               ~s|manual administrators (en): revoke_a_leavers_access, step deactivate: the figures after its row are []; the declaration says ["3-deactivated"]|
             ]
    end

    test "a layout without the contents list is refused, naming the missing contents",
         %{declared: declared, manual: manual, opts: opts} = context do
      {payload, _rendered, content} = built(context, "en")
      rendered = edited(payload, content, opts, "#paper-outline()", "")

      assert {:error, problems} =
               Paper.gate(rendered, payload, opts[:theme], declared, manual, opts)

      assert problems == [
               "manual administrators (en): revoke_a_leavers_access: the contents list has no entry for it",
               "manual administrators (en): create_and_rename_a_team: the contents list has no entry for it"
             ]
    end

    test "steps printed in another order fail read-back, so the gate refuses the manual",
         %{declared: declared, manual: manual, opts: opts} = context do
      {payload, _rendered, content} = built(context, "en")

      rendered =
        edited(
          payload,
          content,
          opts,
          ".enumerate().map(((i, row)) =>",
          ".enumerate().rev().map(((i, row)) =>"
        )

      assert {:error, ["manual administrators (en): read-back is failed, not passed" | problems]} =
               Paper.gate(rendered, payload, opts[:theme], declared, manual, opts)

      assert "  {:mismatch, :order, \"journeys/0/steps/1\"}" in problems
    end

    test "a step's figure printed again under another step fails read-back, so the gate refuses it",
         %{declared: declared, manual: manual, opts: opts} = context do
      {payload, _rendered, content} = built(context, "en")
      [first | _] = hd(payload.sections)["figures"]

      rendered =
        edited(
          payload,
          content,
          opts,
          "for f in shown { paper-section-figure(s, f.key) }",
          "for f in shown { paper-section-figure(s, f.key) }\n" <>
            "          if i == 2 { paper-section-figure(s, figures.first().key) }"
        )

      assert {:error, ["manual administrators (en): read-back is failed, not passed" | problems]} =
               Paper.gate(rendered, payload, opts[:theme], declared, manual, opts)

      assert "  {:mismatch, :figure, \"journeys/0/#{first["key"]}\"}" in problems
    end

    test "an approved figure swapped on disk is refused as altered before anything renders", %{
      root: root,
      declared: declared,
      manual: manual,
      opts: opts
    } do
      {:ok, journeys} = Lock.read(root)
      figure = journeys.journeys[@revoke]["en"].figures |> Map.values() |> hd()
      path = Path.join(Lock.approved_dir(root, "en", @revoke), figure.file)
      File.write!(path, Raster.encode(Runs.raster(40, 30, [], <<1, 2, 3, 255>>)))

      assert {:error, problems} = Manual.content(root, declared, manual, "en", opts)
      assert Enum.any?(problems, &(&1 =~ "#{@revoke} (en) is altered"))
      assert Paper.make(root, declared, manual, "en", opts) == {:error, problems}
    end

    test "a figure over the decoded-size limit refuses the manual, naming it",
         %{root: root, declared: declared, manual: manual, opts: opts} do
      {:ok, content} = Manual.content(root, declared, manual, "en", opts)
      max = Paper.limits()[:max_figure_pixels]

      huge =
        update_in(content.journeys, fn [revoke | rest] ->
          steps =
            List.update_at(revoke.steps, 1, fn step ->
              %{step | figures: Enum.map(step.figures, &%{&1 | width: max, height: 2})}
            end)

          [%{revoke | steps: steps} | rest]
        end)

      assert Paper.payload(huge, declared, manual) ==
               {:error,
                [
                  "#{@revoke}, step find_the_person (en): figure people does not print: has #{2 * max} pixels, more than #{max}"
                ]}
    end
  end

  describe "determinism" do
    @pinned %{
      "en" => "eae02b0e2423645a22244aa3c38831dd627f0ff20e28ab2fa7259bdb1bf5d7d0",
      "fr" => "784e92d74d85bd548f28e98f835beb87a6fe70738a16053d0b21b51d0152e79c"
    }

    test "in-VM twice and isolated give the same bytes, and the digest is pinned", context do
      for locale <- ["en", "fr"] do
        {payload, rendered, content} = built(context, locale)
        theme = context.opts[:theme]

        digests =
          for isolate? <- [false, false, true] do
            {:ok, again} =
              Render.render(
                Paper.Layout,
                theme,
                payload,
                [],
                Paper.limits() ++ [figures: Paper.figures(content), isolate?: isolate?]
              )

            again.digest
          end

        assert Enum.uniq(digests) == [rendered.digest]
        assert rendered.digest == @pinned[locale], "#{locale}: #{rendered.digest}"
      end
    end
  end

  describe "generate/4, write!/2 and check/4" do
    setup %{root: root, declared: declared, manuals: manuals, opts: opts} do
      {:ok, made} = Paper.generate(root, declared, manuals, opts)
      Paper.write!(root, made)
      %{made: made}
    end

    test "writes a PDF per locale and a lock of what each was made from", %{
      root: root,
      declared: declared,
      made: made,
      manual: manual,
      opts: opts
    } do
      assert {:ok, lock} = ManualLock.read(root)
      assert File.read!(ManualLock.path(root)) == ManualLock.encode(lock)
      {:ok, journeys} = Lock.read(root)

      for %{locale: locale, bytes: bytes} <- made do
        entry = lock["manuals"]["administrators"][locale]
        {:ok, content} = Manual.content(root, declared, manual, locale, opts)
        assert File.read!(ManualLock.pdf_path(root, "administrators", locale)) == bytes
        assert entry["file"] == "manuals/administrators/#{locale}.pdf"
        assert entry["pdf_sha256"] == AshJourneys.Json.sha256(bytes)
        assert entry["manual_hash"] == manual.hash
        assert entry["pages"] >= 1
        assert byte_size(entry["document_id"]) == 32
        assert entry["layout"]["hash"] == AshPaper.Layout.of(Paper.Layout).hash
        assert entry["schema"]["hash"] == AshPaper.Schema.hash(Paper.Schema)

        assert entry["theme"] == %{
                 "key" => "test-carlito",
                 "version" => 1,
                 "hash" => AshPaper.Theme.hash(opts[:theme])
               }

        assert Map.keys(entry["pins"]) |> Enum.sort() ==
                 ~w(ash_typst fonts paper_lib paper_lib:paper-exact.typ paper_lib:paper-figures.typ paper_lib:paper-sections.typ typst)

        for journey <- content.journeys do
          approved = journeys.journeys[journey.id][locale]

          figures =
            for step <- journey.steps,
                figure <- step.figures,
                into: %{},
                do: {"#{step.name}.#{figure.name}", Json.sha256(figure.bytes)}

          assert map_size(figures) == 2

          assert entry["journeys"][journey.id] == %{
                   "hash" => approved.hash,
                   "manifest_sha256" => approved.manifest_sha256,
                   "figures" => figures
                 }
        end
      end
    end

    test "check passes on an untouched tree", %{
      root: root,
      declared: declared,
      manuals: m,
      opts: o
    } do
      assert Paper.check(root, declared, m, o) == :ok
    end

    test "check fails when a journey is approved again", %{
      root: root,
      declared: declared,
      manuals: manuals,
      opts: opts
    } do
      approve!(root, declared, "ci-2", <<200, 40, 60, 255>>)
      assert {:error, problems} = Paper.check(root, declared, manuals, opts)

      assert Enum.any?(
               problems,
               &(&1 =~
                   ~r/^manual administrators \(en\): journeys.revoke_a_leavers_access.manifest_sha256 is "\w+" in the lock, "\w+" now$/)
             )

      assert Enum.any?(
               problems,
               &(&1 =~
                   "manual administrators (fr): priv/journeys/manuals/administrators/fr.pdf is not the PDF the manual renders to")
             )
    end

    test "check names a figure whose published bytes are not the ones the lock records", %{
      root: root,
      declared: declared,
      manuals: manuals,
      manual: manual,
      opts: opts
    } do
      {:ok, lock} = ManualLock.read(root)
      at = ["manuals", "administrators", "fr", "journeys", @revoke, "figures"]
      now = get_in(lock, at ++ ["deactivate.deactivated"])
      other = String.duplicate("0", 64)

      File.write!(
        ManualLock.path(root),
        ManualLock.encode(put_in(lock, at ++ ["deactivate.deactivated"], other))
      )

      assert Paper.check(root, declared, manuals, opts) ==
               {:error,
                [
                  "manual administrators (fr): journeys.#{@revoke}.figures.deactivate.deactivated is #{inspect(other)} in the lock, #{inspect(now)} now"
                ]}

      # What the lock records is the digest of the bytes the site publishes.
      {:ok, content} = Manual.content(root, declared, manual, "fr", opts)
      deactivate = content.journeys |> hd() |> Map.fetch!(:steps) |> Enum.at(2)
      assert [%{bytes: bytes}] = deactivate.figures
      assert now == Json.sha256(bytes)
    end

    test "check fails when the manual's declaration changes", %{
      root: root,
      declared: declared,
      manual: manual,
      opts: opts
    } do
      reordered = %{manual | journeys: Enum.reverse(manual.journeys)}
      reordered = %{reordered | hash: Manual.hash(reordered)}

      assert {:error, problems} =
               Paper.check(root, declared, %{"administrators" => reordered}, opts)

      assert "manual administrators (en): manual_hash is #{inspect(manual.hash)} in the lock, #{inspect(reordered.hash)} now" in problems
    end

    test "check fails when the theme changes", %{
      root: root,
      declared: declared,
      manuals: manuals
    } do
      serif = PaperTheme.theme("caladea")

      assert {:error, problems} =
               Paper.check(root, declared, manuals, theme: serif, manifest_opts: @manifest_opts)

      assert "manual administrators (en): theme.key is \"test-carlito\" in the lock, \"test-caladea\" now" in problems
      assert Enum.any?(problems, &(&1 =~ "manual administrators (en): theme.hash is"))
    end

    test "check fails when the lock was made under another layout or with other pins", %{
      root: root,
      declared: declared,
      manuals: manuals,
      opts: opts
    } do
      {:ok, lock} = ManualLock.read(root)

      older =
        lock
        |> put_in(
          ["manuals", "administrators", "en", "layout", "hash"],
          String.duplicate("a", 64)
        )
        |> put_in(["manuals", "administrators", "fr", "pins", "typst"], "0.0.1")

      File.write!(ManualLock.path(root), ManualLock.encode(older))
      assert {:error, problems} = Paper.check(root, declared, manuals, opts)

      assert Enum.any?(
               problems,
               &(&1 =~
                   ~s|manual administrators (en): layout.hash is "#{String.duplicate("a", 64)}" in the lock|)
             )

      assert Enum.any?(
               problems,
               &(&1 =~ ~s|manual administrators (fr): pins.typst is "0.0.1" in the lock|)
             )
    end

    test "check fails when a PDF's bytes change, or it is missing", %{
      root: root,
      declared: declared,
      manuals: manuals,
      opts: opts
    } do
      path = ManualLock.pdf_path(root, "administrators", "en")
      File.write!(path, File.read!(path) <> "\n")
      File.rm!(ManualLock.pdf_path(root, "administrators", "fr"))
      assert {:error, problems} = Paper.check(root, declared, manuals, opts)

      assert [
               "manual administrators (en): priv/journeys/manuals/administrators/en.pdf is not the PDF the manual renders to" <>
                 _,
               "manual administrators (fr): priv/journeys/manuals/administrators/fr.pdf is missing"
             ] = problems
    end

    test "check fails when the lock is edited, or only reformatted", %{
      root: root,
      declared: declared,
      manuals: manuals,
      opts: opts
    } do
      {:ok, lock} = ManualLock.read(root)
      edited = put_in(lock, ["manuals", "administrators", "en", "pages"], 99)
      File.write!(ManualLock.path(root), ManualLock.encode(edited))
      assert {:error, [problem]} = Paper.check(root, declared, manuals, opts)
      assert problem =~ "manual administrators (en): pages is 99 in the lock"

      File.write!(ManualLock.path(root), Jason.encode!(lock))

      assert Paper.check(root, declared, manuals, opts) ==
               {:error,
                ["priv/journeys/manuals.lock.json is not as mix ash_journeys.manual writes it"]}
    end

    test "check refuses a top-level key in the lock that the task does not write", %{
      root: root,
      declared: declared,
      manuals: manuals,
      opts: opts
    } do
      {:ok, lock} = ManualLock.read(root)
      File.write!(ManualLock.path(root), ManualLock.encode(Map.put(lock, "approved_by", "me")))

      assert Paper.check(root, declared, manuals, opts) ==
               {:error,
                ["priv/journeys/manuals.lock.json has a key the task does not write: approved_by"]}
    end

    test "check names a manual nothing makes any more, and a stray PDF", %{
      root: root,
      declared: declared,
      opts: opts
    } do
      File.write!(Path.join(ManualLock.dir(root), "notes.pdf"), "x")
      assert {:error, problems} = Paper.check(root, declared, %{}, opts)

      assert "manual administrators (en) is in the lock, but no configured manual makes it" in problems

      assert "priv/journeys/manuals/notes.pdf is not a manual any configured manual makes" in problems
    end
  end

  describe "stale/3" do
    test "after an approval, the manuals holding the journey are stale until made again", %{
      root: root,
      declared: declared,
      manuals: manuals,
      opts: opts
    } do
      {:ok, journeys} = Lock.read(root)

      assert ManualLock.stale(nil, manuals, journeys) == [
               {"administrators", "en", ["it has not been made"]},
               {"administrators", "fr", ["it has not been made"]}
             ]

      {:ok, made} = Paper.generate(root, declared, manuals, opts)
      Paper.write!(root, made)
      {:ok, lock} = ManualLock.read(root)
      assert ManualLock.stale(lock, manuals, journeys) == []

      approve!(root, declared, "ci-2", <<200, 40, 60, 255>>)
      {:ok, journeys} = Lock.read(root)

      assert ManualLock.stale(lock, manuals, journeys) == [
               {"administrators", "en",
                ["#{@revoke} was approved again", "#{@team} was approved again"]},
               {"administrators", "fr",
                ["#{@revoke} was approved again", "#{@team} was approved again"]}
             ]
    end
  end
end

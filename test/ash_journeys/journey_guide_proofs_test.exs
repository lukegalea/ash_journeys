defmodule AshJourneys.JourneyGuideProofsTest do
  @moduledoc """
  What a guide read proves. A proof reads the approved run and checks every figure of
  it, so a read proves only the guides it returns, and what it leaves out it leaves out
  before proving anything. Counted with the runtime's own call counts.
  """

  # The journeys and the project root are application configuration, and the call
  # counts are the node's.
  use ExUnit.Case, async: false

  alias AshJourneys.{Approval, Lock, Raster}
  alias AshJourneys.JourneyGuide.Read
  alias AshJourneys.Test.{Domain, JourneyGuide, Offboarding, PurposeJourneys, Runs}

  @remove "remove_a_person"
  @every "remove_a_person_for_every_purpose"
  @revoke "revoke_a_leavers_access"
  @not_docs "check_a_removal"

  # How many figures proving each guide checks.
  @figures %{@remove => 1, @every => 1, @revoke => 2}

  @proof {Lock, :verify, 6}
  @measure {Raster, :measure, 1}
  @decode {Raster, :decode, 1}

  setup context do
    root = Runs.root(context)
    modules = [Offboarding, PurposeJourneys]
    {:ok, declared} = Lock.declared(modules)

    for id <- [@remove, @every, @revoke], do: Runs.write!(root, declared, "ci-1", id, "en")
    assert {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

    previous = Application.fetch_env!(:ash_journeys, :journeys)
    Application.put_env(:ash_journeys, :journeys, modules)
    Application.put_env(:ash_journeys, :root, root)

    on_exit(fn ->
      Application.put_env(:ash_journeys, :journeys, previous)
      Application.delete_env(:ash_journeys, :root)
      for mfa <- [@proof, @measure, @decode], do: :erlang.trace_pattern(mfa, false, [:call_count])
    end)

    %{root: root}
  end

  describe "a reader whose policy admits one guide" do
    test "causes one proof, whatever the read" do
      opts = [actor: %{guides: [@remove]}]

      for read <- [
            fn -> Domain.reader_guides!("en", opts) end,
            fn -> Domain.reader_guides_for_surface!(:people, "en", opts) end,
            fn -> [Domain.reader_guide!(@remove, "en", opts)] end
          ] do
        assert {[%{id: @remove, status: :proven, title: "Remove a person"}], proofs} =
                 counted(read)

        assert proofs == %{proofs: 1, figures: @figures[@remove]}
      end
    end

    test "is not told of another by a filter, a sort, a page or a request for it" do
      opts = [actor: %{guides: [@remove]}]
      ids = fn query -> Domain.reader_guides!("en", [query: query] ++ opts) |> ids() end

      assert ids.(filter: [id: @revoke]) == []
      assert ids.(filter: [or: [[id: @revoke], [status: :proven]]]) == [@remove]
      assert ids.(filter: [title: "Revoke a leaver's access"]) == []
      assert ids.(sort: [title: :desc]) == [@remove]
      assert ids.(limit: 1, offset: 1) == []
      assert ids.(limit: 10) == [@remove]

      assert {{:error, hidden}, %{proofs: 0, figures: 0}} =
               counted(fn -> Domain.reader_guide(@revoke, "en", opts) end)

      assert {:error, missing} = Domain.reader_guide("no_such_journey", "en", opts)
      assert kinds(hidden) == kinds(missing)
    end

    test "is not told that a journey is no guide, unless the policy admits its id" do
      assert {:error, hidden} =
               Domain.reader_guide(@not_docs, "en", actor: %{guides: [@remove]})

      refute Exception.message(hidden) =~ "not a guide"

      assert {:error, refused} =
               Domain.reader_guide(@not_docs, "en", actor: %{guides: [@not_docs]})

      assert Exception.message(refused) =~ "journey #{@not_docs} is not a guide: "
    end

    test "has no proof made for them when no guide is theirs" do
      assert {[], %{proofs: 0, figures: 0}} =
               counted(fn -> Domain.reader_guides!("en", actor: %{guides: []}) end)
    end
  end

  describe "a read of every guide" do
    test "proves each once" do
      assert {guides, %{proofs: 3, figures: 4}} = counted(fn -> Domain.guides!("en") end)
      assert ids(guides) == [@remove, @every, @revoke]
      assert Enum.all?(guides, &(&1.status == :proven))
    end

    test "with an offset and a limit proves the page" do
      assert page([limit: 1], 1) == [@remove]
      assert page([limit: 1, offset: 1], 1) == [@every]
      assert page([limit: 1, sort: [id: :desc]], 1) == [@revoke]
      assert page([limit: 0], 0) == []
      assert page([offset: 3], 0) == []
    end

    test "filtered by what a journey declares proves the ones that match" do
      assert page([filter: [surfaces: ["people"]]], 2) == [@remove, @every]
      assert page([filter: [kind: :tutorial, status: :proven]], 2) == [@remove, @every]
      assert page([filter: [not: [id: @revoke]]], 2) == [@remove, @every]
    end

    test "filtered by what only a proof says stops once the limit is met" do
      assert page([filter: [status: :proven], limit: 1], 1) == [@remove]
      assert page([filter: [status: :proven], limit: 1, offset: 1], 2) == [@every]
      assert page([filter: [title: "Revoke a leaver's access"], limit: 1], 3) == [@revoke]
      assert page([filter: [status: :proven]], 3) == [@remove, @every, @revoke]
    end

    test "sorted by what only a proof says proves every one before it takes the page" do
      assert page([sort: [title: :desc], limit: 1], 3) == [@revoke]
    end
  end

  test "a filter that comes out as nil matches no guide, and proves none" do
    nothing = %Ash.Filter{resource: JourneyGuide, expression: nil}
    query = Ash.Query.for_read(JourneyGuide, :read, %{locale: "en"})

    assert {{:ok, []}, %{proofs: 0}} =
             counted(fn -> Read.read(%{query | filter: nothing}, nil, [], %{}) end)
  end

  test "a figure is decoded once, and one that changed since is still refused", %{root: root} do
    Domain.guides!("en")
    {guides, %{proofs: 3, figures: 4}} = counted(fn -> Domain.guides!("en") end)
    assert calls(@decode) == 0
    assert Enum.all?(guides, &(&1.status == :proven))

    dir = Lock.approved_dir(root, "en", @remove)
    [figure] = Path.wildcard(Path.join(dir, "*.png"))
    File.write!(figure, Raster.encode(Runs.raster(41, 30)))

    assert %{status: :altered, reasons: [reason]} = Domain.guide!(@remove, "en")
    assert reason =~ "is not the file the lock approved"
  end

  test "a guide that is not proven still says nothing but why", %{root: root} do
    File.write!(Path.join([Lock.approved_dir(root, "en", @remove), "manifest.json"]), "{}")

    opts = [actor: %{guides: [@remove]}]
    assert [guide] = Domain.reader_guides!("en", opts)
    assert %{status: :altered, reasons: [_ | _], title: nil, steps: nil, proof: nil} = guide
    assert Domain.reader_guides!("en", [query: [filter: [status: :proven]]] ++ opts) == []
  end

  defp page(query, proofs) do
    assert {guides, %{proofs: ^proofs}} = counted(fn -> Domain.guides!("en", query: query) end)
    ids(guides)
  end

  defp ids(guides), do: Enum.map(guides, & &1.id)

  # The kinds of error, without the id each names.
  defp kinds(error),
    do: for(%struct{} <- error.errors, do: struct)

  # `fun`'s result, and how many proofs and figure checks it caused.
  defp counted(fun) do
    for {module, _, _} = mfa <- [@proof, @measure, @decode] do
      Code.ensure_loaded!(module)
      assert :erlang.trace_pattern(mfa, true, [:call_count]) == 1
    end

    result = fun.()
    {result, %{proofs: calls(@proof), figures: calls(@measure)}}
  end

  defp calls(mfa) do
    {:call_count, count} = :erlang.trace_info(mfa, :call_count)
    count
  end
end

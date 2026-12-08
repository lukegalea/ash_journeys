defmodule AshJourneys.FigureStoreDirectoryTest do
  use ExUnit.Case, async: false

  alias AshJourneys.FigureStore.Directory
  alias AshJourneys.{Json, Raster}
  alias AshJourneys.Test.Runs

  @png Raster.encode(Runs.raster())
  @meta %{
    journey: "revoke_a_leavers_access",
    locale: "en",
    run: "ci-1",
    step: "open",
    figure: "page"
  }

  setup context do
    root = Runs.root(context)
    Application.put_env(:ash_journeys, :evidence_root, Path.join(root, "evidence"))
    ExUnit.Callbacks.on_exit(fn -> Application.delete_env(:ash_journeys, :evidence_root) end)

    %{root: root}
  end

  test "archives bytes under their digest and reads them back", %{root: root} do
    assert {:ok, ref} = Directory.put(@png, @meta)
    assert ref == Json.sha256(@png)

    path = Path.join([root, "evidence", "figures", ref])
    assert File.read!(path) == @png
    assert {:ok, @png} = Directory.fetch(ref)
  end

  test "a figure already in the store is answered, never rewritten", %{root: root} do
    assert {:ok, ref} = Directory.put(@png, @meta)
    path = Path.join([root, "evidence", "figures", ref])
    stat = File.stat!(path, time: :posix)

    assert {:ok, ^ref} = Directory.put(@png, @meta)
    assert File.stat!(path, time: :posix) == stat
    assert File.read!(path) == @png
  end

  test "refuses meta that misses a key, or whose value is not a name" do
    assert {:error, {:bad_meta, [:step]}} = Directory.put(@png, Map.delete(@meta, :step))
    assert {:error, {:bad_meta, [:run]}} = Directory.put(@png, %{@meta | run: nil})
  end

  test "refuses a reference that is not a digest" do
    assert {:error, {:bad_ref, "nope"}} = Directory.fetch("nope")
    assert {:error, {:bad_ref, 42}} = Directory.fetch(42)
    assert {:error, {:bad_ref, _ref}} = Directory.fetch(String.upcase(Json.sha256(@png)))
  end

  test "a digest that is not in the store is not found" do
    assert {:error, :not_found} = Directory.fetch(String.duplicate("a", 64))
  end
end

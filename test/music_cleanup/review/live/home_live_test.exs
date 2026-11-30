defmodule MusicCleanup.Review.HomeLiveTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  alias MusicCleanup.Db
  alias MusicCleanup.Review.Store
  @endpoint MusicCleanup.Review.Endpoint

  setup do
    start_supervised!({MusicCleanup.Review.Supervisor, db_path: ":memory:", port: 0, config: %{}})
    {:ok, conn: build_conn()}
  end

  defp exec(sql, params \\ []), do: :ok = Store.read(&Db.execute(&1, sql, params))

  defp file(attrs) do
    a = Map.merge(%{path: "/m/a.mp3", original_path: "/m/a.mp3", format: "mp3"}, Map.new(attrs))
    cols = Map.keys(a)

    exec(
      "INSERT INTO files (#{Enum.join(cols, ",")}) VALUES (#{Enum.map_join(cols, ",", fn _ -> "?" end)})",
      Map.values(a)
    )
  end

  test "shows files queue counts and blocking guidance", %{conn: conn} do
    file(path: "/m/1.mp3", original_path: "/m/1.mp3", status: "unidentifiable")
    file(path: "/m/2.mp3", original_path: "/m/2.mp3", needs_review: 1)
    {:ok, _v, html} = live(conn, "/")
    assert html =~ "2 / 2"
    assert html =~ ~s(href="/files")
    assert html =~ "Clear Groups, Files and Artists before running mix music.tag"
  end

  test "tag guidance when only duplicates remain, then Phase F when none", %{conn: conn} do
    exec("INSERT INTO duplicate_groups (fingerprint, resolved) VALUES ('fp', 0)")
    {:ok, view, html} = live(conn, "/")
    assert html =~ "mix music.tag can run now"
    assert html =~ "0 files will be skipped until their duplicate group is confirmed"
    refute html =~ "Phase F"

    exec("UPDATE duplicate_groups SET resolved = 1")
    {:ok, _v, html} = live(conn, "/")
    assert html =~ "mix music.organize (Phase F) is next"
    assert render(view) =~ "mix music.tag can run now"
  end

  test "refresh note appears only when matched files lack confidence", %{conn: conn} do
    {:ok, _v, html} = live(conn, "/")
    refute html =~ "refresh-note"
    file(status: "matched")
    {:ok, _v, html} = live(conn, "/")

    assert html =~
             "1 files identified before confidence tracking; run mix music.identify --refresh"
  end

  test "keys navigate and unknown keys are ignored", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    render_hook(view, "key", %{"key" => "x"})
    catch_navigation(view, "3", "/artists")
  end

  defp catch_navigation(view, key, to) do
    assert {:error, {:live_redirect, %{to: ^to}}} = render_hook(view, "key", %{"key" => key})
  end

  test "all four keys map to routes", %{conn: conn} do
    for {k, to} <- [{"1", "/groups"}, {"2", "/files"}, {"4", "/duplicates"}] do
      {:ok, view, _} = live(conn, "/")
      catch_navigation(view, k, to)
    end
  end

  test "undo reverts newest batch; revert button enabled only for it", %{conn: conn} do
    file(status: "unidentifiable")
    {:ok, [[id]]} = Store.read(&Db.query(&1, "SELECT id FROM files", []))

    {:ok, _} =
      Store.label([{:update, "files", id, %{needs_review: 0, review_notes: "review:accept"}}])

    {:ok, view, html} = live(conn, "/")
    assert html =~ "review:accept"
    assert html =~ "file ##{id}"
    refute has_element?(view, "#batches button[disabled]")

    render_hook(view, "key", %{"key" => "z"})
    # undo batch is now newest and not itself undoable; button disabled everywhere
    assert has_element?(view, "#batches button[disabled]")
    refute has_element?(view, "#batches button:not([disabled])")
  end

  test "undo with nothing to undo flashes an error", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")
    assert render_hook(view, "undo", %{}) =~ "nothing_to_undo"
  end

  test "undo of a tagged file's batch says to use mix music.undo", %{conn: conn} do
    file(status: "tagged", tagged_at: "2026-01-01")
    {:ok, [[id]]} = Store.read(&Db.query(&1, "SELECT id FROM files", []))
    {:ok, _} = Store.label([{:update, "files", id, %{needs_review: 0}}])
    {:ok, view, _} = live(conn, "/")
    assert render_hook(view, "undo", %{}) =~ "already tagged; run mix music.undo first"
  end
end

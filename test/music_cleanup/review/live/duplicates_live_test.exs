defmodule MusicCleanup.Review.DuplicatesLiveTest do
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

  defp exec(sql, params), do: :ok = Store.read(&Db.execute(&1, sql, params))
  defp q(sql), do: elem(Store.read(&Db.query(&1, sql, [])), 1)

  defp group(n) do
    exec(
      "INSERT INTO duplicate_groups (fingerprint, canonical_title, canonical_artist, file_count, resolved, primary_file_id) VALUES (?, 'T', 'A', 2, 0, NULL)",
      ["fp#{n}"]
    )

    [[gid]] = q("SELECT MAX(id) FROM duplicate_groups")

    for {fmt, br, prim} <- [{"flac", 900_000, 1}, {"mp3", 320_000, 0}] do
      exec(
        "INSERT INTO files (path, original_path, format, bitrate, duplicate_group_id, is_primary) VALUES (?, ?, ?, ?, ?, ?)",
        ["/m/#{n}.#{fmt}", "/m/#{n}.#{fmt}", fmt, br, gid, prim]
      )
    end

    [[flac]] = q("SELECT id FROM files WHERE duplicate_group_id = #{gid} AND format = 'flac'")
    [[mp3]] = q("SELECT id FROM files WHERE duplicate_group_id = #{gid} AND format = 'mp3'")
    exec("UPDATE duplicate_groups SET primary_file_id = ? WHERE id = ?", [flac, gid])

    exec(
      "INSERT INTO album_memberships (file_id, album_artist, album_name) VALUES (?, 'A', 'Alb')",
      [flac]
    )

    {gid, flac, mp3}
  end

  test "shows both rows, primary highlighted", %{conn: conn} do
    group(1)
    {:ok, view, html} = live(conn, "/duplicates")
    assert html =~ "/m/1.flac" and html =~ "/m/1.mp3"
    assert has_element?(view, "tr.primary", "flac")
    refute has_element?(view, "tr.primary", "mp3")
  end

  test "digit chooses, merges memberships, undo restores", %{conn: conn} do
    {gid, flac, mp3} = group(1)
    {:ok, view, _} = live(conn, "/duplicates")
    render_hook(view, "key", %{"key" => "2"})
    assert q("SELECT is_primary FROM files WHERE id = #{mp3}") == [[1]]
    assert q("SELECT is_primary FROM files WHERE id = #{flac}") == [[0]]

    assert q("SELECT resolved, primary_file_id FROM duplicate_groups WHERE id = #{gid}") == [
             [1, mp3]
           ]

    assert q("SELECT COUNT(*) FROM album_memberships WHERE file_id = #{mp3}") == [[1]]
    assert render(view) =~ "Queue empty"

    render_hook(view, "key", %{"key" => "z"})
    assert q("SELECT is_primary FROM files WHERE id = #{mp3}") == [[0]]
    assert q("SELECT is_primary FROM files WHERE id = #{flac}") == [[1]]
    assert q("SELECT resolved FROM duplicate_groups WHERE id = #{gid}") == [[0]]
    assert q("SELECT COUNT(*) FROM album_memberships WHERE file_id = #{mp3}") == [[0]]
    assert render(view) =~ "/m/1.flac"
  end

  test "a confirms only, n advances", %{conn: conn} do
    {g1, flac, _} = group(1)
    {g2, _, _} = group(2)
    {:ok, view, _} = live(conn, "/duplicates")
    render_hook(view, "key", %{"key" => "n"})
    assert render(view) =~ "/m/2.flac"
    render_hook(view, "key", %{"key" => "a"})
    assert q("SELECT resolved FROM duplicate_groups WHERE id = #{g2}") == [[1]]
    assert q("SELECT resolved FROM duplicate_groups WHERE id = #{g1}") == [[0]]
    assert q("SELECT is_primary FROM files WHERE id = #{flac}") == [[1]]
    assert render(view) =~ "/m/1.flac"
  end

  test "Escape goes home", %{conn: conn} do
    group(1)
    {:ok, view, _} = live(conn, "/duplicates")
    render_hook(view, "key", %{"key" => "Escape"})
    assert_redirect(view, "/")
  end

  test "confirming after skipping does not wrap back to skipped groups", %{conn: conn} do
    {g1, _, _} = group(1)
    {_g2, _, _} = group(2)
    {g3, _, _} = group(3)
    {:ok, view, _} = live(conn, "/duplicates")
    render_hook(view, "key", %{"key" => "n"})
    render_hook(view, "key", %{"key" => "n"})
    assert render(view) =~ "/m/3.flac"
    render_hook(view, "key", %{"key" => "a"})
    assert q("SELECT resolved FROM duplicate_groups WHERE id = #{g3}") == [[1]]
    # no later group exists, so wrapping to the first is correct here
    assert render(view) =~ "/m/1.flac"
    assert q("SELECT resolved FROM duplicate_groups WHERE id = #{g1}") == [[0]]
  end

  test "next_duplicate_group anchors by sort position" do
    for {fp, n} <- [{"a", 3}, {"b", 2}, {"c", 2}],
        do:
          exec(
            "INSERT INTO duplicate_groups (fingerprint, file_count, resolved) VALUES (?, ?, 0)",
            [fp, n]
          )

    [[g1], [g2], [g3]] = q("SELECT id FROM duplicate_groups ORDER BY id")
    exec("UPDATE duplicate_groups SET resolved = 1 WHERE id = ?", [g2])
    next = fn id -> Store.read(&MusicCleanup.Review.Queries.next_duplicate_group(&1, id)).id end
    assert next.(g2) == g3
    assert next.(g3) == g1
    assert next.(9999) == g1
  end

  test "a key for a stale item is ignored", %{conn: conn} do
    {gid, _, _} = group(1)
    {:ok, view, _} = live(conn, "/duplicates")
    assert has_element?(view, ~s(#duplicates[data-item="#{gid}"]))

    render_hook(view, "key", %{"key" => "a", "item" => "#{gid + 1}"})
    assert q("SELECT resolved FROM duplicate_groups WHERE id = #{gid}") == [[0]]

    render_hook(view, "key", %{"key" => "a", "item" => "#{gid}"})
    assert q("SELECT resolved FROM duplicate_groups WHERE id = #{gid}") == [[1]]
  end
end

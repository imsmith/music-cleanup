defmodule MusicCleanup.Review.StoreTest do
  use ExUnit.Case, async: false

  alias MusicCleanup.Db
  alias MusicCleanup.Review.Store

  setup do
    start_supervised!({Phoenix.PubSub, name: MusicCleanup.Review.PubSub})
    s = start_supervised!({Store, db_path: ":memory:", name: :store_test})
    %{store: s}
  end

  test "label updates and records old values", %{store: s} do
    file_id = insert_file(s, status: "unidentifiable", needs_review: 1)

    {:ok, batch} =
      Store.label(s, [
        {:update, "files", file_id, %{needs_review: 0, review_notes: "review:accept"}}
      ])

    assert read_col(s, "files", file_id, "needs_review") == 0

    {:ok, rows} =
      Store.read(
        s,
        &Db.query(&1, "SELECT field, old_value, new_value FROM changelog WHERE batch_id = ?", [
          batch
        ])
      )

    assert ["needs_review", "1", "0"] in rows
  end

  test "undo_last restores updates, deletes inserts, re-inserts deletes", %{store: s} do
    file_id = insert_file(s, status: "matched")
    m1 = insert_membership(s, file_id, "The Wall")

    {:ok, _} =
      Store.label(s, [
        {:delete, "album_memberships", m1},
        {:insert, "album_memberships",
         %{
           file_id: file_id,
           album_artist: "Pink Floyd",
           album_name: "DSOTM",
           is_original: 1,
           source: "review"
         }},
        {:update, "files", file_id, %{clean_album: "DSOTM"}}
      ])

    {:ok, _} = Store.undo_last(s)
    assert memberships(s, file_id) == [{m1, "The Wall"}]
    assert read_col(s, "files", file_id, "clean_album") == nil
  end

  test "undo_last refuses when file already tagged", %{store: s} do
    file_id = insert_file(s, status: "tagged", tagged_at: "2026-01-01")
    {:ok, _} = Store.label(s, [{:update, "files", file_id, %{needs_review: 0}}])
    assert {:error, :already_tagged} = Store.undo_last(s)
  end

  test "counts reflect queue definitions", %{store: s} do
    insert_file(s, status: "unidentifiable", needs_review: 1, original_path: "/a/1.mp3")
    insert_file(s, status: "unidentifiable", needs_review: 1, original_path: "/a/2.mp3")
    insert_file(s, status: "matched", needs_review: 0, original_path: "/b/1.mp3")
    assert %{groups: {1, 1}, files: {2, 2}} = Store.counts(s)
  end

  test "counts exclude a dismissed file from remaining but keep its dir in the groups total", %{
    store: s
  } do
    insert_file(s, status: "unidentifiable", needs_review: 1, original_path: "/a/1.mp3")

    insert_file(s,
      status: "unidentifiable",
      needs_review: 0,
      review_notes: "review:dismissed",
      original_path: "/c/1.mp3"
    )

    assert %{groups: {1, 2}, files: {1, 2}} = Store.counts(s)
  end

  test "label rolls back entirely when a later op fails", %{store: s} do
    file_id = insert_file(s, needs_review: 1)

    assert {:error, _} =
             Store.label(s, [
               {:update, "files", file_id, %{needs_review: 0}},
               {:update, "no_such_table", 1, %{x: 1}}
             ])

    assert read_col(s, "files", file_id, "needs_review") == 1
    assert {:ok, [[0]]} = Store.read(s, &Db.query(&1, "SELECT COUNT(*) FROM changelog", []))
  end

  test "undo_last walks back one batch per call and restores types", %{store: s} do
    file_id = insert_file(s, confidence: 0.5, clean_year: 1970)
    {:ok, b1} = Store.label(s, [{:update, "files", file_id, %{confidence: 0.9}}])
    {:ok, _} = Store.label(s, [{:update, "files", file_id, %{clean_year: 1973}}])

    assert [%{undoable?: true}, %{batch_id: ^b1, undoable?: false}] = Store.recent_batches(s)

    {:ok, _} = Store.undo_last(s)
    assert read_col(s, "files", file_id, "clean_year") === 1970
    {:ok, _} = Store.undo_last(s)
    assert read_col(s, "files", file_id, "confidence") === 0.5
    assert {:error, :nothing_to_undo} = Store.undo_last(s)
  end

  test "label broadcasts counts", %{store: s} do
    Phoenix.PubSub.subscribe(MusicCleanup.Review.PubSub, "review")
    file_id = insert_file(s, needs_review: 1)
    {:ok, _} = Store.label(s, [{:update, "files", file_id, %{needs_review: 0}}])
    assert_receive {:review_changed, %{files: {0, 0}}}
  end

  test "undo_last ignores CLI Undoer undo batches", %{store: s} do
    file_id = insert_file(s, needs_review: 1)
    {:ok, _} = Store.label(s, [{:update, "files", file_id, %{needs_review: 0}}])
    cli_undo(s)
    {:ok, _} = Store.undo_last(s)
    assert read_col(s, "files", file_id, "needs_review") == 1
  end

  test "undo_last after a Store undo and a CLI undo reverts the older live batch", %{store: s} do
    file_id = insert_file(s, clean_year: 1970)
    {:ok, _} = Store.label(s, [{:update, "files", file_id, %{clean_year: 1971}}])
    {:ok, _} = Store.label(s, [{:update, "files", file_id, %{clean_album: "R2"}}])
    {:ok, _} = Store.undo_last(s)
    {:ok, _} = Store.label(s, [{:update, "files", file_id, %{clean_album: "R3"}}])
    cli_undo(s)
    {:ok, _} = Store.undo_last(s)
    # R3 reverted, R1 still applied
    assert read_col(s, "files", file_id, "clean_album") == nil
    assert read_col(s, "files", file_id, "clean_year") == 1971
    {:ok, _} = Store.undo_last(s)
    assert read_col(s, "files", file_id, "clean_year") == 1970
    assert {:error, :nothing_to_undo} = Store.undo_last(s)
  end

  test "undo_last handles the same update twice in one batch", %{store: s} do
    # Already 0, so both changelog rows are identical: (needs_review, "0", "0").
    file_id = insert_file(s, needs_review: 0)
    op = {:update, "files", file_id, %{needs_review: 0}}
    {:ok, _} = Store.label(s, [op, op])
    assert {:ok, _} = Store.undo_last(s)
    assert read_col(s, "files", file_id, "needs_review") == 0
  end

  test "undo_last rolls back when a reverted row is gone or a value is corrupt", %{store: s} do
    file_id = insert_file(s, needs_review: 1)
    m = insert_membership(s, file_id, "The Wall")
    {:ok, _} = Store.label(s, [{:update, "album_memberships", m, %{album_name: "Animals"}}])
    exec(s, "DELETE FROM album_memberships WHERE id = ?", [m])
    assert {:error, {:row_missing, "album_memberships", ^m}} = Store.undo_last(s)

    {:ok, batch} = Store.label(s, [{:update, "files", file_id, %{needs_review: 0}}])
    exec(s, "UPDATE changelog SET old_value = 'x' WHERE batch_id = ?", [batch])
    assert {:error, {:bad_value, "files", "needs_review", "x"}} = Store.undo_last(s)
    assert read_col(s, "files", file_id, "needs_review") == 0
  end

  # Mirrors lib/music_cleanup/undoer.ex: action 'undo', no table_name.
  defp cli_undo(s) do
    exec(
      s,
      "INSERT INTO changelog (batch_id, action, field, timestamp) VALUES ('cli', 'undo', 'tag', datetime('now'))",
      []
    )
  end

  defp exec(s, sql, params), do: :ok = Store.read(s, &Db.execute(&1, sql, params))

  defp insert_file(s, attrs) do
    attrs =
      Map.merge(
        %{path: "/music/x.mp3", original_path: "/music/x.mp3", format: "mp3"},
        Map.new(attrs)
      )

    {:ok, [[id]]} = insert(s, "files", attrs)
    id
  end

  defp insert_membership(s, file_id, album_name) do
    {:ok, [[id]]} =
      insert(s, "album_memberships", %{
        file_id: file_id,
        album_artist: "Pink Floyd",
        album_name: album_name
      })

    id
  end

  defp insert(s, table, attrs) do
    cols = Map.keys(attrs)
    marks = Enum.map_join(cols, ", ", fn _ -> "?" end)

    Store.read(s, fn db ->
      :ok =
        Db.execute(
          db,
          "INSERT INTO #{table} (#{Enum.join(cols, ", ")}) VALUES (#{marks})",
          Map.values(attrs)
        )

      Db.query(db, "SELECT last_insert_rowid()", [])
    end)
  end

  defp read_col(s, table, id, col) do
    {:ok, [[v]]} = Store.read(s, &Db.query(&1, "SELECT #{col} FROM #{table} WHERE id = ?", [id]))
    v
  end

  defp memberships(s, file_id) do
    {:ok, rows} =
      Store.read(
        s,
        &Db.query(
          &1,
          "SELECT id, album_name FROM album_memberships WHERE file_id = ? ORDER BY id",
          [
            file_id
          ]
        )
      )

    Enum.map(rows, &List.to_tuple/1)
  end

  test "undo_last refuses a duplicates confirm whose member file is tagged", %{store: s} do
    {:ok, [[gid]]} = insert(s, "duplicate_groups", %{fingerprint: "fp", resolved: 0})
    insert_file(s, status: "tagged", tagged_at: "2026-01-01", duplicate_group_id: gid)
    {:ok, _} = Store.label(s, [{:update, "duplicate_groups", gid, %{resolved: 1}}])
    assert {:error, :already_tagged} = Store.undo_last(s)
    assert read_col(s, "duplicate_groups", gid, "resolved") == 1
  end
end

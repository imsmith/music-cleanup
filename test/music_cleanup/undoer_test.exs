defmodule MusicCleanup.UndoerTest do
  use ExUnit.Case, async: true

  alias MusicCleanup.{Db, Tagger, Undoer}
  alias MusicCleanup.Db.Migrations

  setup do
    {:ok, db} = Db.open(":memory:")
    :ok = Migrations.run(db)

    # Insert a test file in 'tagged' state
    :ok =
      Db.execute(db, """
      INSERT INTO files (path, original_path, format, status, tagged_at, is_primary, clean_artist, clean_title)
      VALUES ('/tmp/test.flac', '/tmp/test.flac', 'flac', 'tagged', datetime('now'), 1, 'Artist', 'Title')
      """)

    {:ok, [[file_id]]} = Db.query(db, "SELECT last_insert_rowid()")

    # Create a batch with changelog entries
    batch_id = Tagger.generate_batch_id()
    :ok = Tagger.log_change(db, batch_id, file_id, "artist", nil, "Artist")
    :ok = Tagger.log_change(db, batch_id, file_id, "title", nil, "Title")

    on_exit(fn -> Db.close(db) end)

    %{db: db, file_id: file_id, batch_id: batch_id}
  end

  test "list_batches returns recent batches with correct counts", %{db: db, batch_id: batch_id} do
    batches = Undoer.list_batches(db)

    assert length(batches) == 1
    batch = hd(batches)
    assert batch.batch_id == batch_id
    assert batch.change_count == 2
    assert batch.actions == "tag_write"
    assert batch.first_at != nil
    assert batch.last_at != nil
  end

  test "undo_batch reverses tag changes and reverts status to matched", %{
    db: db,
    file_id: file_id,
    batch_id: batch_id
  } do
    {:ok, count} = Undoer.undo_batch(db, batch_id)
    assert count == 2

    {:ok, [[status, tagged_at]]} =
      Db.query(db, "SELECT status, tagged_at FROM files WHERE id = ?1", [file_id])

    assert status == "matched"
    assert tagged_at == nil
  end

  test "undo is logged to changelog with action='undo'", %{db: db, batch_id: batch_id} do
    {:ok, _count} = Undoer.undo_batch(db, batch_id)

    {:ok, undo_rows} =
      Db.query(db, "SELECT action FROM changelog WHERE action = 'undo'")

    assert length(undo_rows) == 2
    assert Enum.all?(undo_rows, fn [action] -> action == "undo" end)
  end

  test "last_batch_id returns most recent batch_id", %{db: db, batch_id: batch_id} do
    assert Undoer.last_batch_id(db) == batch_id
  end

  test "last_batch_id returns nil when no non-undo batches exist", %{db: db} do
    # Clean out all changelog entries
    :ok = Db.execute(db, "DELETE FROM changelog")

    assert Undoer.last_batch_id(db) == nil
  end

  test "undo_last undoes the most recent batch", %{db: db, file_id: file_id} do
    {:ok, count} = Undoer.undo_last(db)
    assert count == 2

    {:ok, [[status]]} =
      Db.query(db, "SELECT status FROM files WHERE id = ?1", [file_id])

    assert status == "matched"
  end

  test "list_batches excludes undo entries from results", %{db: db, batch_id: batch_id} do
    # Undo the batch (creates undo entries)
    {:ok, _} = Undoer.undo_batch(db, batch_id)

    batches = Undoer.list_batches(db)

    # Original batch still shows (its tag_write entries are still there)
    assert length(batches) == 1
    # But the undo batch itself should not appear as a separate batch
    batch_ids = Enum.map(batches, & &1.batch_id)
    assert batch_id in batch_ids
  end

  test "review batches are invisible to list_batches and undo_last", %{
    db: db,
    file_id: file_id,
    batch_id: batch_id
  } do
    :ok =
      Db.execute(
        db,
        """
        INSERT INTO changelog (batch_id, file_id, action, field, old_value, new_value, timestamp,
                               table_name, row_id)
        VALUES ('review-batch', ?1, 'review', 'review_notes', NULL, 'review:accept',
                datetime('now', '+1 minute'), 'files', ?1)
        """,
        [file_id]
      )

    assert [%{batch_id: ^batch_id}] = Undoer.list_batches(db)
    assert {:ok, 2} = Undoer.undo_last(db)

    {:ok, [[status]]} = Db.query(db, "SELECT status FROM files WHERE id = ?1", [file_id])
    assert status == "matched"
  end
end

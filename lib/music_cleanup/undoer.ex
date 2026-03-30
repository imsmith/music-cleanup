defmodule MusicCleanup.Undoer do
  @moduledoc """
  Reverses batched changelog operations (tag writes) by batch_id.
  """

  alias MusicCleanup.Db

  @doc """
  List recent batches from changelog, excluding undo entries.
  Returns up to 20 batches ordered by most recent first.
  """
  @spec list_batches(Exqlite.Sqlite3.db()) :: [map()]
  def list_batches(db) do
    sql = """
    SELECT batch_id,
           COUNT(*) AS change_count,
           MIN(timestamp) AS first_at,
           MAX(timestamp) AS last_at,
           GROUP_CONCAT(DISTINCT action) AS actions
    FROM changelog
    WHERE action != 'undo'
    GROUP BY batch_id
    ORDER BY MAX(timestamp) DESC
    LIMIT 20
    """

    {:ok, rows} = Db.query(db, sql)

    Enum.map(rows, fn [batch_id, change_count, first_at, last_at, actions] ->
      %{
        batch_id: batch_id,
        change_count: change_count,
        first_at: first_at,
        last_at: last_at,
        actions: actions
      }
    end)
  end

  @doc """
  Return the most recent batch_id from changelog (excluding undo actions).
  Returns nil if no batches exist.
  """
  @spec last_batch_id(Exqlite.Sqlite3.db()) :: String.t() | nil
  def last_batch_id(db) do
    sql = """
    SELECT batch_id FROM changelog
    WHERE action != 'undo'
    ORDER BY timestamp DESC, id DESC
    LIMIT 1
    """

    case Db.query(db, sql) do
      {:ok, [[batch_id]]} -> batch_id
      {:ok, []} -> nil
    end
  end

  @doc """
  Undo all changes in a batch by reverting file status to 'matched'
  and clearing tagged_at. Logs each reversal as an 'undo' action.

  Returns `{:ok, count}` of entries undone.
  """
  @spec undo_batch(Exqlite.Sqlite3.db(), String.t()) :: {:ok, non_neg_integer()}
  def undo_batch(db, batch_id) do
    sql = """
    SELECT id, file_id, action, field, old_value, new_value
    FROM changelog
    WHERE batch_id = ?1 AND action != 'undo'
    ORDER BY id DESC
    """

    {:ok, rows} = Db.query(db, sql, [batch_id])
    undo_batch_id = MusicCleanup.Tagger.generate_batch_id()

    count =
      Enum.reduce(rows, 0, fn [_id, file_id, action, field, _old_value, _new_value], acc ->
        if action == "tag_write" do
          Db.execute(
            db,
            "UPDATE files SET status = 'matched', tagged_at = NULL WHERE id = ?1",
            [file_id]
          )
        end

        Db.execute(
          db,
          """
          INSERT INTO changelog (batch_id, file_id, action, field, old_value, new_value, timestamp)
          VALUES (?1, ?2, 'undo', ?3, NULL, NULL, datetime('now'))
          """,
          [undo_batch_id, file_id, field]
        )

        acc + 1
      end)

    {:ok, count}
  end

  @doc """
  Convenience: undo the most recent batch.
  Returns `{:ok, count}` or `{:ok, 0}` if no batches exist.
  """
  @spec undo_last(Exqlite.Sqlite3.db()) :: {:ok, non_neg_integer()}
  def undo_last(db) do
    case last_batch_id(db) do
      nil -> {:ok, 0}
      batch_id -> undo_batch(db, batch_id)
    end
  end
end

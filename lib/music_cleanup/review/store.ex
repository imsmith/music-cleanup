defmodule MusicCleanup.Review.Store do
  @moduledoc """
  Sole owner of the review tool's SQLite connection.

  Every review write goes through `label/2`: one transaction, one changelog
  batch, each changed value logged with enough information for `undo_last/1`
  to replay it backwards (`review` = column update, `review_insert` = new row,
  `review_delete` = one row per non-NULL column of a removed row).

  Undo reverts the newest review batch not yet cancelled by a Store undo
  batch (see `undo_target/1`).

  Table and column names are checked against the schema read at startup
  before being interpolated into SQL.
  """
  use GenServer

  alias MusicCleanup.Db
  alias MusicCleanup.Tagger

  @topic "review"
  @pubsub MusicCleanup.Review.PubSub

  # ponytail: single-owner GenServer; move to a pool if reads ever block

  def start_link(opts),
    do: GenServer.start_link(__MODULE__, opts, name: opts[:name] || __MODULE__)

  @doc "Run `fun.(db)` inside the Store process and return its result."
  def read(store \\ __MODULE__, fun), do: GenServer.call(store, {:read, fun}, 30_000)

  @doc "Queue sizes as `{remaining, total}` per queue, plus `skipped_by_dedup`."
  def counts(store \\ __MODULE__), do: GenServer.call(store, :counts, 30_000)

  @doc """
  Apply `ops` in one transaction under a fresh batch id. Ops:
  `{:update, table, id, changes}`, `{:insert, table, attrs}`, `{:delete, table, id}`.
  """
  def label(store \\ __MODULE__, ops), do: GenServer.call(store, {:label, ops}, 30_000)

  @doc "Revert the newest not-yet-undone review batch."
  def undo_last(store \\ __MODULE__), do: GenServer.call(store, :undo_last, 30_000)

  @doc "Newest batches first: `%{batch_id, at, notes, file_id, undoable?}`."
  def recent_batches(store \\ __MODULE__, limit \\ 20),
    do: GenServer.call(store, {:recent_batches, limit}, 30_000)

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    {:ok, db} = Db.open(opts[:db_path])
    :ok = Db.Migrations.run(db)
    {:ok, %{db: db, schema: load_schema(db)}}
  end

  @impl true
  def terminate(_reason, %{db: db}), do: Db.close(db)

  @impl true
  def handle_call({:read, fun}, _from, state), do: {:reply, fun.(state.db), state}

  def handle_call(:counts, _from, state), do: {:reply, do_counts(state.db), state}

  def handle_call({:label, ops}, _from, state) do
    batch = Tagger.generate_batch_id()
    reply = transaction(state.db, fn -> run_ops(state, batch, ops) end, batch)
    {:reply, broadcast(reply, state.db), state}
  end

  def handle_call(:undo_last, _from, state) do
    reply =
      case undo_target(state.db) do
        nil -> {:error, :nothing_to_undo}
        batch -> undo_batch(state, batch)
      end

    {:reply, broadcast(reply, state.db), state}
  end

  def handle_call({:recent_batches, limit}, _from, state),
    do: {:reply, do_recent_batches(state.db, limit), state}

  # --- schema -----------------------------------------------------------

  # Schema is fixed once migrations have run, so it is read once here.
  defp load_schema(db) do
    {:ok, tables} =
      Db.query(
        db,
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
        []
      )

    Map.new(tables, fn [t] ->
      {:ok, cols} = Db.query(db, "PRAGMA table_info(#{t})", [])
      {t, Enum.map(cols, fn [_cid, name, type | _] -> {name, type} end)}
    end)
  end

  defp columns(state, table) do
    case Map.fetch(state.schema, table) do
      {:ok, cols} -> {:ok, cols}
      :error -> {:error, {:unknown_table, table}}
    end
  end

  defp check_columns(cols, table, names) do
    case Enum.reject(names, &List.keymember?(cols, &1, 0)) do
      [] -> :ok
      bad -> {:error, {:unknown_columns, table, bad}}
    end
  end

  # --- label ------------------------------------------------------------

  defp transaction(db, fun, ok_value) do
    with :ok <- Db.execute(db, "BEGIN IMMEDIATE", []),
         :ok <- fun.(),
         :ok <- Db.execute(db, "COMMIT", []) do
      {:ok, ok_value}
    else
      {:error, _} = err ->
        Db.execute(db, "ROLLBACK", [])
        err
    end
  end

  defp run_ops(state, batch, ops) do
    Enum.reduce_while(ops, :ok, fn op, :ok ->
      case run_op(state, batch, op) do
        :ok -> {:cont, :ok}
        err -> {:halt, err}
      end
    end)
  end

  defp run_op(state, batch, {:update, table, id, changes}) do
    changes = normalize(changes)
    names = Map.keys(changes)

    with {:ok, cols} <- columns(state, table),
         :ok <- check_columns(cols, table, names),
         {:ok, [old]} <- select_row(state.db, table, id, names ++ fk_col(cols)),
         :ok <- update_row(state.db, table, id, changes) do
      file_id = file_id_for(table, id, Enum.at(old, length(names)))

      names
      |> Enum.zip(old)
      |> each_ok(fn {col, old_v} ->
        log(state.db, batch, "review", file_id, table, id, col, old_v, changes[col])
      end)
    else
      {:ok, []} -> {:error, {:not_found, table, id}}
      err -> err
    end
  end

  defp run_op(state, batch, {:insert, table, attrs}) do
    attrs = normalize(attrs)
    names = Map.keys(attrs)

    with {:ok, cols} <- columns(state, table),
         :ok <- check_columns(cols, table, names),
         :ok <- insert_row(state.db, table, attrs) do
      {:ok, id} = Exqlite.Sqlite3.last_insert_rowid(state.db)
      file_id = file_id_for(table, id, attrs["file_id"])
      log(state.db, batch, "review_insert", file_id, table, id, nil, nil, nil)
    end
  end

  defp run_op(state, batch, {:delete, table, id}) do
    with {:ok, cols} <- columns(state, table),
         names = Enum.map(cols, &elem(&1, 0)),
         {:ok, [row]} <- select_row(state.db, table, id, names),
         values = Map.new(Enum.zip(names, row)),
         file_id = file_id_for(table, id, values["file_id"]),
         :ok <-
           values
           |> Enum.reject(fn {_, v} -> is_nil(v) end)
           |> each_ok(fn {col, v} ->
             log(state.db, batch, "review_delete", file_id, table, id, col, v, nil)
           end) do
      Db.execute(state.db, "DELETE FROM #{table} WHERE id = ?", [id])
    else
      {:ok, []} -> {:error, {:not_found, table, id}}
      err -> err
    end
  end

  defp run_op(_state, _batch, op), do: {:error, {:bad_op, op}}

  defp normalize(map) do
    Map.new(map, fn
      {k, true} -> {to_string(k), 1}
      {k, false} -> {to_string(k), 0}
      {k, v} -> {to_string(k), v}
    end)
  end

  defp fk_col(cols), do: if(List.keymember?(cols, "file_id", 0), do: ["file_id"], else: [])

  defp file_id_for("files", id, _row_file_id), do: id
  defp file_id_for(_table, _id, row_file_id), do: row_file_id

  defp select_row(db, table, id, names),
    do: Db.query(db, "SELECT #{Enum.join(names, ", ")} FROM #{table} WHERE id = ?", [id])

  defp update_row(db, table, id, changes) do
    {names, values} = Enum.unzip(changes)
    set = Enum.map_join(names, ", ", &"#{&1} = ?")
    Db.execute(db, "UPDATE #{table} SET #{set} WHERE id = ?", values ++ [id])
  end

  defp insert_row(db, table, attrs) do
    {names, values} = Enum.unzip(attrs)
    marks = Enum.map_join(names, ", ", fn _ -> "?" end)
    Db.execute(db, "INSERT INTO #{table} (#{Enum.join(names, ", ")}) VALUES (#{marks})", values)
  end

  defp log(db, batch, action, file_id, table, row_id, field, old_v, new_v) do
    Db.execute(
      db,
      """
      INSERT INTO changelog
        (batch_id, file_id, action, field, old_value, new_value, timestamp, table_name, row_id)
      VALUES (?, ?, ?, ?, ?, ?, datetime('now'), ?, ?)
      """,
      [batch, file_id, action, field, str(old_v), str(new_v), table, row_id]
    )
  end

  defp str(nil), do: nil
  defp str(v), do: to_string(v)

  defp each_ok(enum, fun) do
    Enum.reduce_while(enum, :ok, fn x, :ok ->
      case fun.(x) do
        :ok -> {:cont, :ok}
        err -> {:halt, err}
      end
    end)
  end

  # --- undo -------------------------------------------------------------

  # Every Store undo batch carries one marker row (table_name = 'changelog',
  # old_value = the batch it cancelled). CLI Undoer 'undo' rows have no marker
  # and so never count as cancelling a review batch.
  defp undo_target(db) do
    {:ok, rows} =
      Db.query(
        db,
        """
        SELECT batch_id FROM changelog
        WHERE action IN ('review', 'review_insert', 'review_delete')
          AND batch_id NOT IN (
            SELECT old_value FROM changelog
            WHERE action = 'undo' AND table_name = 'changelog' AND old_value IS NOT NULL)
        GROUP BY batch_id ORDER BY MAX(id) DESC LIMIT 1
        """,
        []
      )

    case rows do
      [[batch]] -> batch
      [] -> nil
    end
  end

  # A Duplicates confirm logs only the group row, so its members are checked too.
  defp tagged?(db, batch) do
    {:ok, [[n]]} =
      Db.query(
        db,
        """
        SELECT COUNT(*) FROM files WHERE tagged_at IS NOT NULL
        AND (id IN (SELECT file_id FROM changelog WHERE batch_id = ?1)
          OR duplicate_group_id IN (
            SELECT row_id FROM changelog
            WHERE batch_id = ?1 AND table_name = 'duplicate_groups'))
        """,
        [batch]
      )

    n > 0
  end

  defp undo_batch(state, batch) do
    undo_id = Tagger.generate_batch_id()

    transaction(
      state.db,
      fn ->
        if tagged?(state.db, batch) do
          {:error, :already_tagged}
        else
          with :ok <- replay(state, batch, undo_id),
               do: log(state.db, undo_id, "undo", nil, "changelog", nil, "batch_id", batch, nil)
        end
      end,
      undo_id
    )
  end

  defp replay(state, batch, undo_id) do
    {:ok, rows} =
      Db.query(
        state.db,
        """
        SELECT id, file_id, action, field, old_value, new_value,
               COALESCE(table_name, 'files'), COALESCE(row_id, file_id)
        FROM changelog WHERE batch_id = ? ORDER BY id DESC
        """,
        [batch]
      )

    # A deleted row's columns are consecutive and must be re-inserted together.
    rows
    |> Enum.chunk_by(fn [id, _, action, _, _, _, table, row_id] ->
      if action == "review_delete", do: {table, row_id}, else: id
    end)
    |> each_ok(fn chunk ->
      with :ok <- revert(state, chunk) do
        each_ok(chunk, fn [_, file_id, _, field, old_v, new_v, table, row_id] ->
          log(state.db, undo_id, "undo", file_id, table, row_id, field, new_v, old_v)
        end)
      end
    end)
  end

  defp revert(state, [[_, _, "review", field, old_v, _, table, row_id]]) do
    with {:ok, cols} <- columns(state, table),
         {:ok, value} <- restore(cols, table, field, old_v),
         :ok <- update_row(state.db, table, row_id, %{field => value}) do
      touched(state.db, table, row_id)
    end
  end

  defp revert(state, [[_, _, "review_insert", _, _, _, table, row_id]]) do
    with :ok <- Db.execute(state.db, "DELETE FROM #{table} WHERE id = ?", [row_id]) do
      touched(state.db, table, row_id)
    end
  end

  defp revert(state, [[_, _, "review_delete", _, _, _, table, _] | _] = chunk) do
    with {:ok, cols} <- columns(state, table),
         {:ok, attrs} <- restore_row(cols, table, chunk) do
      insert_row(state.db, table, attrs)
    end
  end

  defp restore_row(cols, table, chunk) do
    Enum.reduce_while(chunk, {:ok, %{}}, fn [_, _, _, field, old_v | _], {:ok, acc} ->
      case restore(cols, table, field, old_v) do
        {:ok, v} -> {:cont, {:ok, Map.put(acc, field, v)}}
        err -> {:halt, err}
      end
    end)
  end

  defp touched(db, table, row_id) do
    case Exqlite.Sqlite3.changes(db) do
      {:ok, 0} -> {:error, {:row_missing, table, row_id}}
      {:ok, _} -> :ok
      err -> err
    end
  end

  defp restore(_cols, _table, _field, nil), do: {:ok, nil}

  defp restore(cols, table, field, value) do
    parsed =
      case List.keyfind(cols, field, 0) do
        {_, type} when type in ["INTEGER", "BOOLEAN"] -> Integer.parse(value)
        {_, "REAL"} -> Float.parse(value)
        _ -> {value, ""}
      end

    case parsed do
      {v, ""} -> {:ok, v}
      _ -> {:error, {:bad_value, table, field, value}}
    end
  end

  # --- counts / history -------------------------------------------------

  defp do_counts(db) do
    {:ok, paths} =
      Db.query(
        db,
        "SELECT original_path FROM files WHERE " <> MusicCleanup.Review.Queries.review_open_sql(),
        []
      )

    {:ok, decided_paths} =
      Db.query(db, "SELECT original_path FROM files WHERE review_notes LIKE 'review:%'", [])

    groups = paths |> Enum.uniq_by(fn [p] -> Path.dirname(p) end) |> length()

    # A directory counts toward the total while any file in it is open or decided.
    groups_total =
      (paths ++ decided_paths) |> Enum.uniq_by(fn [p] -> Path.dirname(p) end) |> length()

    files = length(paths)

    decided = scalar(db, "SELECT COUNT(*) FROM files WHERE review_notes LIKE 'review:%'")

    artists =
      scalar(db, "SELECT COUNT(*) FROM artists WHERE status IN ('pending', 'unresolvable')")

    artists_done =
      scalar(db, "SELECT COUNT(*) FROM artists WHERE status IN ('resolved', 'skipped')")

    %{
      groups: {groups, groups_total},
      files: {files, files + decided},
      artists: {artists, artists + artists_done},
      duplicates:
        {scalar(db, "SELECT COUNT(*) FROM duplicate_groups WHERE resolved = 0"),
         scalar(db, "SELECT COUNT(*) FROM duplicate_groups")},
      skipped_by_dedup:
        scalar(db, """
        SELECT COUNT(*) FROM files f JOIN duplicate_groups g ON f.duplicate_group_id = g.id
        WHERE f.status = 'matched' AND f.is_primary = 1 AND g.resolved = 0
        """)
    }
  end

  defp scalar(db, sql) do
    {:ok, [[n]]} = Db.query(db, sql, [])
    n
  end

  defp do_recent_batches(db, limit) do
    {:ok, rows} =
      Db.query(
        db,
        """
        SELECT c.batch_id, MIN(c.timestamp),
          (SELECT action FROM changelog x WHERE x.batch_id = c.batch_id ORDER BY id LIMIT 1),
          (SELECT new_value FROM changelog x
             WHERE x.batch_id = c.batch_id AND field = 'review_notes' ORDER BY id LIMIT 1),
          (SELECT file_id FROM changelog x
             WHERE x.batch_id = c.batch_id AND file_id IS NOT NULL ORDER BY id LIMIT 1)
        FROM changelog c GROUP BY c.batch_id ORDER BY MAX(c.id) DESC LIMIT ?
        """,
        [limit]
      )

    target = undo_target(db)
    undoable = target != nil and not tagged?(db, target)

    Enum.map(rows, fn [batch, at, action, notes, file_id] ->
      %{
        batch_id: batch,
        at: at,
        # An undo batch's review_notes row carries the restored value, not a note.
        notes: if(action == "undo" or is_nil(notes), do: action, else: notes),
        file_id: file_id,
        undoable?: undoable and batch == target
      }
    end)
  end

  defp broadcast({:ok, _} = reply, db) do
    Phoenix.PubSub.broadcast(@pubsub, @topic, {:review_changed, do_counts(db)})
    reply
  end

  defp broadcast(reply, _db), do: reply
end

defmodule MusicCleanup.Deduplicator do
  @moduledoc """
  Groups duplicate files by AcoustID and picks the best-quality copy as primary.
  """

  alias MusicCleanup.Db

  @format_rank %{"flac" => 1, "ogg" => 2, "mp3" => 3}

  @doc """
  Groups files sharing the same acoustid (with status 'matched' or 'fingerprinted')
  that appear at least twice.

  Returns `[%{acoustid: "acid-1", file_ids: [1, 2]}, ...]`.
  """
  @spec group_by_acoustid(Exqlite.Sqlite3.db()) :: [map()]
  def group_by_acoustid(db) do
    sql = """
    SELECT acoustid, GROUP_CONCAT(id) AS file_ids, COUNT(*) AS cnt
    FROM files
    WHERE acoustid IS NOT NULL AND status IN ('matched', 'fingerprinted')
    GROUP BY acoustid
    HAVING cnt >= 2
    """

    {:ok, rows} = Db.query(db, sql)

    Enum.map(rows, fn [acoustid, file_ids_str, _cnt] ->
      ids =
        file_ids_str
        |> String.split(",")
        |> Enum.map(&String.to_integer/1)

      %{acoustid: acoustid, file_ids: ids}
    end)
  end

  @doc """
  Given a list of file IDs, picks the best-quality file as primary.

  Ranking: flac(1) > ogg(2) > mp3(3). Within same format, higher bitrate wins.
  Returns the winning file ID.
  """
  @spec pick_primary(Exqlite.Sqlite3.db(), [integer()]) :: integer()
  def pick_primary(db, file_ids) do
    placeholders = Enum.map_join(file_ids, ", ", fn _ -> "?" end)

    sql = "SELECT id, format, bitrate FROM files WHERE id IN (#{placeholders})"

    {:ok, rows} = Db.query(db, sql, file_ids)

    rows
    |> Enum.sort_by(fn [_id, format, bitrate] ->
      rank = Map.get(@format_rank, format, 99)
      {rank, -(bitrate || 0)}
    end)
    |> hd()
    |> List.first()
  end

  @doc """
  Runs full deduplication: groups by acoustid, picks primaries, creates
  duplicate_groups, updates files, and merges album memberships.

  Returns `{:ok, count}` of new groups created.
  """
  @spec dedup(Exqlite.Sqlite3.db()) :: {:ok, non_neg_integer()}
  def dedup(db) do
    groups = group_by_acoustid(db)

    count =
      Enum.reduce(groups, 0, fn %{acoustid: acoustid, file_ids: file_ids}, acc ->
        if acoustid_group_exists?(db, acoustid) do
          acc
        else
          primary_id = pick_primary(db, file_ids)

          :ok =
            Db.execute(
              db,
              """
              INSERT INTO duplicate_groups (fingerprint, acoustid, file_count, primary_file_id)
              VALUES (?, ?, ?, ?)
              """,
              ["", acoustid, length(file_ids), primary_id]
            )

          {:ok, [[group_id]]} = Db.query(db, "SELECT last_insert_rowid()")

          Enum.each(file_ids, fn fid ->
            is_primary = if fid == primary_id, do: 1, else: 0

            :ok =
              Db.execute(
                db,
                "UPDATE files SET duplicate_group_id = ?, is_primary = ? WHERE id = ?",
                [group_id, is_primary, fid]
              )
          end)

          merge_album_memberships(db, primary_id, file_ids -- [primary_id])

          acc + 1
        end
      end)

    {:ok, count}
  end

  defp acoustid_group_exists?(db, acoustid) do
    {:ok, rows} =
      Db.query(db, "SELECT 1 FROM duplicate_groups WHERE acoustid = ? LIMIT 1", [acoustid])

    rows != []
  end

  @membership_cols ~w(album_artist album_name album_year edition album_type track_number disc_number mbid_release source)a

  @doc """
  Membership rows on `other_ids` whose `(album_artist, album_name)` is absent on
  `primary_id`, as insert-ready maps with `file_id` set to `primary_id`.
  """
  @spec memberships_to_merge(term(), integer(), [integer()]) :: [map()]
  def memberships_to_merge(db, primary_id, other_ids) do
    {:ok, have} =
      Db.query(
        db,
        "SELECT album_artist, album_name FROM album_memberships WHERE file_id = ?",
        [primary_id]
      )

    other_ids
    |> Enum.flat_map(fn other_id ->
      {:ok, rows} =
        Db.query(
          db,
          "SELECT #{Enum.join(Enum.map(@membership_cols, &to_string/1), ", ")} FROM album_memberships WHERE file_id = ?",
          [other_id]
        )

      rows
    end)
    |> Enum.uniq_by(fn [artist, album | _] -> [artist, album] end)
    |> Enum.reject(fn [artist, album | _] -> [artist, album] in have end)
    |> Enum.map(fn row ->
      Map.put(Map.new(Enum.zip(@membership_cols, row)), :file_id, primary_id)
    end)
  end

  defp merge_album_memberships(db, primary_id, other_ids) do
    for row <- memberships_to_merge(db, primary_id, other_ids) do
      cols = Map.keys(row)
      names = Enum.map(cols, &to_string/1)

      :ok =
        Db.execute(
          db,
          "INSERT INTO album_memberships (#{Enum.join(names, ", ")}) VALUES (#{Enum.map_join(cols, ", ", fn _ -> "?" end)})",
          Enum.map(cols, &Map.fetch!(row, &1))
        )
    end

    :ok
  end
end

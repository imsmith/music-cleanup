defmodule MusicCleanup.Review.Queries do
  @moduledoc "Read-side queries for the review screens."
  alias MusicCleanup.Db

  @file_cols ~w(id path format bitrate sample_rate duration_ms size_bytes is_primary)a

  @doc """
  First unresolved duplicate group (largest `file_count` first), or the first
  unresolved one sorting after `after_id` (even if that group is now resolved),
  wrapping to the first. `nil` when none remain.
  """
  def next_duplicate_group(db, after_id \\ nil) do
    order = "ORDER BY file_count DESC, id ASC LIMIT 1"

    {:ok, anchor} =
      Db.query(db, "SELECT file_count FROM duplicate_groups WHERE id = ?", [after_id])

    after_rows =
      case anchor do
        [[fc]] ->
          {:ok, rows} =
            Db.query(
              db,
              "SELECT id FROM duplicate_groups WHERE resolved = 0 AND (file_count < ?1 OR (file_count = ?1 AND id > ?2)) " <>
                order,
              [fc, after_id]
            )

          rows

        _ ->
          []
      end

    {:ok, first} =
      Db.query(db, "SELECT id FROM duplicate_groups WHERE resolved = 0 " <> order, [])

    case after_rows ++ first do
      [[id] | _] -> load_group(db, id)
      [] -> nil
    end
  end

  @doc "Group by id with its files (`is_primary DESC, id ASC`), or nil."
  def load_group(db, id) do
    {:ok, rows} =
      Db.query(
        db,
        "SELECT id, canonical_title, canonical_artist, primary_file_id, resolved FROM duplicate_groups WHERE id = ?",
        [id]
      )

    case rows do
      [[id, title, artist, primary, resolved]] ->
        {:ok, files} =
          Db.query(
            db,
            "SELECT #{Enum.join(@file_cols, ", ")} FROM files WHERE duplicate_group_id = ? ORDER BY is_primary DESC, id ASC",
            [id]
          )

        %{
          id: id,
          canonical_title: title,
          canonical_artist: artist,
          primary_file_id: primary,
          resolved: resolved,
          files: Enum.map(files, &(@file_cols |> Enum.zip(&1) |> Map.new()))
        }

      _ ->
        nil
    end
  end

  @doc """
  Next unresolved artist (`pending`/`unresolvable`) in `file_count DESC, id ASC`
  order after `after_id` (even if that artist is now resolved), wrapping to the
  first. `nil` when none remain.
  """
  def next_artist(db, after_id \\ nil) do
    # ponytail: ranks every artist in Elixir; push into SQL if artist count gets large.
    {:ok, rows} =
      Db.query(
        db,
        """
        SELECT a.id, a.status,
          (SELECT count(DISTINCT f.id) FROM files f
            WHERE f.raw_artist IN (SELECT raw_name FROM artist_aliases WHERE artist_id = a.id)
               OR f.raw_album_artist IN (SELECT raw_name FROM artist_aliases WHERE artist_id = a.id)) AS fc
        FROM artists a ORDER BY fc DESC, a.id ASC
        """,
        []
      )

    open = Enum.filter(rows, fn [_, st, _] -> st in ["pending", "unresolvable"] end)

    after_rows =
      case Enum.find(rows, fn [id, _, _] -> id == after_id end) do
        [_, _, fc] ->
          Enum.filter(open, fn [id, _, c] -> c < fc or (c == fc and id > after_id) end)

        nil ->
          []
      end

    case after_rows ++ open do
      [[id, _, _] | _] -> load_artist(db, id)
      [] -> nil
    end
  end

  @doc "Artist by id with aliases, file count and candidates, or nil."
  def load_artist(db, id) do
    {:ok, rows} =
      Db.query(db, "SELECT id, normalized_name, status FROM artists WHERE id = ?", [id])

    case rows do
      [[id, name, status]] ->
        {:ok, aliases} =
          Db.query(
            db,
            "SELECT raw_name FROM artist_aliases WHERE artist_id = ? ORDER BY id",
            [id]
          )

        {:ok, [[fc]]} =
          Db.query(
            db,
            """
            SELECT count(DISTINCT f.id) FROM files f
            WHERE f.raw_artist IN (SELECT raw_name FROM artist_aliases WHERE artist_id = ?1)
               OR f.raw_album_artist IN (SELECT raw_name FROM artist_aliases WHERE artist_id = ?1)
            """,
            [id]
          )

        {:ok, cands} =
          Db.query(
            db,
            "SELECT id, mbid_artist, candidate_name, score, disambiguation, selected FROM artist_candidates WHERE artist_id = ? ORDER BY score DESC, id ASC",
            [id]
          )

        %{
          id: id,
          normalized_name: name,
          status: status,
          aliases: Enum.map(aliases, &hd/1),
          file_count: fc,
          candidates:
            for [cid, mbid, cname, score, dis, sel] <- cands do
              %{
                id: cid,
                mbid_artist: mbid,
                candidate_name: cname,
                score: score,
                disambiguation: dis,
                selected: sel
              }
            end
        }

      _ ->
        nil
    end
  end

  @review_open """
  (needs_review = 1 OR (status = 'unidentifiable'
    AND (review_notes IS NULL OR review_notes NOT LIKE 'review:%')))
  """

  @doc """
  SQL predicate for files still in the review queue: flagged, or
  unidentifiable with no human (`review:`) decision yet. Shared by the Files
  and Groups queues and `Store.counts/0`.
  """
  def review_open_sql, do: @review_open

  @doc """
  Next file in the review queue (see `review_open_sql/0`) in
  `confidence ASC NULLS LAST, id ASC` order after `after_id` (even if that file
  no longer needs review), wrapping to the first. `nil` when none remain.
  """
  def next_review_file(db, after_id \\ nil) do
    {:ok, rows} =
      Db.query(
        db,
        """
        WITH o AS (
          SELECT id, #{@review_open} AS open,
            ROW_NUMBER() OVER (ORDER BY confidence IS NULL, confidence ASC, id ASC) AS pos
          FROM files)
        SELECT id FROM o WHERE open
        ORDER BY pos <= COALESCE((SELECT pos FROM o WHERE id = ?1), 0), pos
        LIMIT 1
        """,
        [after_id]
      )

    case rows do
      [[id]] -> load_review_file(db, id)
      [] -> nil
    end
  end

  @group_cols ~w(id path raw_title raw_track_num raw_disc_num duration_ms clean_title confidence status raw_album raw_album_artist raw_year)a

  @doc """
  Next source directory (`Path.dirname(original_path)`) with files in the
  review queue (see `review_open_sql/0`), largest open group first, then
  `dir ASC`. `anchor` is `{dir, size}` as the group was shown (a partial apply
  must not move the cursor); returns the first group sorting after it,
  wrapping to the first; nil when none.
  """
  def next_group(db, anchor \\ nil) do
    groups = open_groups(db)

    sorted =
      groups
      |> Enum.map(fn {dir, fs} -> {length(fs), dir} end)
      |> Enum.sort_by(fn {n, dir} -> {-n, dir} end)

    after_rows =
      case anchor do
        {after_dir, size} ->
          Enum.filter(sorted, fn {n, d} -> n < size or (n == size and d > after_dir) end)

        nil ->
          []
      end

    case after_rows ++ sorted do
      [{_, dir} | _] -> group(dir, groups[dir])
      [] -> nil
    end
  end

  @doc "The open group for `dir` (see `next_group/2`), or nil when it has no open files."
  def load_dir(db, dir) do
    case open_groups(db)[dir] do
      nil -> nil
      rows -> group(dir, rows)
    end
  end

  # ponytail: SQLite has no dirname, so every open file is grouped in Elixir;
  # store the dir as a column if the queue outgrows memory.
  defp open_groups(db) do
    cols = Enum.map_join(@group_cols, ", ", &if(&1 == :path, do: "original_path", else: &1))

    {:ok, rows} =
      Db.query(
        db,
        "SELECT #{cols} FROM files WHERE #{@review_open} " <>
          "ORDER BY raw_track_num IS NULL, raw_track_num ASC, original_path ASC",
        []
      )

    rows
    |> Enum.map(&(@group_cols |> Enum.zip(&1) |> Map.new()))
    |> Enum.group_by(&Path.dirname(&1.path))
  end

  defp group(dir, rows) do
    %{
      dir: dir,
      files:
        for r <- rows do
          r
          |> Map.take(
            ~w(id raw_title raw_track_num raw_disc_num duration_ms clean_title confidence status)a
          )
          |> Map.put(:filename, Path.basename(r.path))
        end,
      raw_summary:
        Map.new([album: :raw_album, album_artist: :raw_album_artist, year: :raw_year], fn {k, col} ->
          {k,
           rows
           |> Enum.frequencies_by(&(Map.fetch!(&1, col) || ""))
           |> Enum.sort_by(fn {v, n} -> {-n, v} end)}
        end)
    }
  end

  @raw ~w(artist album_artist album title track_num disc_num year genre)a
  @clean ~w(artist album_artist album title track_num disc_num year date)a
  @top ~w(id path format duration_ms bitrate confidence status review_notes)a
  @mbids ~w(recording release release_group)a

  @doc "File by id shaped for the Files screen (see `next_review_file/2`), or nil."
  def load_review_file(db, id) do
    cols =
      Enum.map(@top, &to_string/1) ++
        Enum.map(@raw, &"raw_#{&1}") ++
        Enum.map(@clean, &"clean_#{&1}") ++ Enum.map(@mbids, &"mbid_#{&1}")

    {:ok, rows} = Db.query(db, "SELECT #{Enum.join(cols, ", ")} FROM files WHERE id = ?", [id])

    case rows do
      [row] ->
        {top, row} = Enum.split(row, length(@top))
        {raw, row} = Enum.split(row, length(@raw))
        {clean, mbids} = Enum.split(row, length(@clean))

        @top
        |> Enum.zip(top)
        |> Map.new()
        |> Map.merge(%{
          raw: Map.new(Enum.zip(@raw, raw)),
          clean: Map.new(Enum.zip(@clean, clean)),
          mbids: Map.new(Enum.zip(@mbids, mbids)),
          memberships:
            rows(
              db,
              ~w(id album_name album_year is_original needs_review review_reason)a,
              "album_memberships WHERE file_id = ? ORDER BY id",
              id
            ),
          candidates:
            rows(
              db,
              ~w(id rank source title artist_credit release_title release_date score mbid_recording selected)a,
              "file_candidates WHERE file_id = ? ORDER BY rank IS NULL, rank ASC, id ASC",
              id
            )
        })

      [] ->
        nil
    end
  end

  defp rows(db, cols, from, id) do
    {:ok, rows} = Db.query(db, "SELECT #{Enum.join(cols, ", ")} FROM #{from}", [id])
    Enum.map(rows, &(cols |> Enum.zip(&1) |> Map.new()))
  end
end

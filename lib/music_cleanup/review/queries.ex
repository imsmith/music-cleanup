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
end

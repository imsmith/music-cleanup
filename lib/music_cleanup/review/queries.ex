defmodule MusicCleanup.Review.Queries do
  @moduledoc "Read-side queries for the review screens."
  alias MusicCleanup.Db

  @file_cols ~w(id path format bitrate sample_rate duration_ms size_bytes is_primary)a

  @doc """
  First unresolved duplicate group (largest `file_count` first), or the one after
  `after_id` in that order (wrapping to the first). `nil` when none remain.
  """
  def next_duplicate_group(db, after_id \\ nil) do
    {:ok, rows} =
      Db.query(
        db,
        "SELECT id FROM duplicate_groups WHERE resolved = 0 ORDER BY file_count DESC, id ASC",
        []
      )

    case List.flatten(rows) do
      [] ->
        nil

      [first | _] = ids ->
        case Enum.drop_while(ids, &(&1 != after_id)) do
          [_, next | _] -> load_group(db, next)
          _ -> load_group(db, first)
        end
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
end

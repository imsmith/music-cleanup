defmodule MusicCleanup.Tagger do
  @moduledoc """
  Writes corrected metadata to audio files via ffmpeg and logs changes to changelog.
  """

  import Bitwise

  alias MusicCleanup.Db

  @metadata_fields [
    {:clean_artist, "artist"},
    {:clean_album_artist, "album_artist"},
    {:clean_album, "album"},
    {:clean_title, "title"},
    {:clean_track_num, "track"},
    {:clean_disc_num, "disc"},
    {:clean_year, "date"},
    {:clean_genre, "genre"}
  ]

  @doc "Generate a UUID v4 string using :crypto.strong_rand_bytes/1."
  @spec generate_batch_id() :: String.t()
  def generate_batch_id do
    <<a1::32, a2::16, _::4, a3::12, _::2, a4::6, a5::8, a6::48>> =
      :crypto.strong_rand_bytes(16)

    # Set version 4 and variant bits (10xx)
    hex = fn val, len -> String.pad_leading(Integer.to_string(val, 16), len, "0") end

    variant_nibble = 0x8 ||| (a4 >>> 4 &&& 0x3)

    [
      hex.(a1, 8),
      "-",
      hex.(a2, 4),
      "-4",
      hex.(a3, 3),
      "-",
      hex.(variant_nibble, 1),
      hex.((a4 &&& 0x3) <<< 8 ||| a5, 3),
      "-",
      hex.(a6, 12)
    ]
    |> IO.iodata_to_binary()
    |> String.downcase()
  end

  @doc """
  Build ffmpeg argument list for writing metadata to an audio file.

  Returns `["-y", "-i", input, "-metadata", "key=value", ..., "-codec", "copy", output]`.
  Nil values are skipped.
  """
  @spec build_ffmpeg_args(String.t(), String.t(), map()) :: [String.t()]
  def build_ffmpeg_args(input, output, metadata) do
    meta_args =
      metadata
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)
      |> Enum.flat_map(fn {k, v} -> ["-metadata", "#{k}=#{v}"] end)

    ["-y", "-i", input] ++ meta_args ++ ["-codec", "copy", output]
  end

  @doc """
  Write metadata to a file via ffmpeg, log changes, and replace the original.

  1. Creates a temp file at `path <> ".tmp"`
  2. Runs ffmpeg with codec copy
  3. On success: logs each field to changelog, renames tmp over original
  4. On failure: removes tmp, returns error
  """
  @spec tag_file(Exqlite.Sqlite3.db(), integer(), String.t(), String.t(), map()) ::
          :ok | {:error, String.t()}
  def tag_file(db, file_id, path, batch_id, metadata) do
    ext = Path.extname(path)
    tmp_path = String.replace_suffix(path, ext, ".tmp" <> ext)
    ffmpeg_meta = metadata_to_ffmpeg(metadata)
    args = build_ffmpeg_args(path, tmp_path, ffmpeg_meta)

    case System.cmd("ffmpeg", args, stderr_to_stdout: true) do
      {_output, 0} ->
        Enum.each(metadata, fn {field, new_value} ->
          log_change(db, batch_id, file_id, to_string(field), nil, to_string(new_value))
        end)

        File.rename!(tmp_path, path)
        :ok

      {output, _exit_code} ->
        File.rm(tmp_path)
        {:error, "ffmpeg failed: #{String.trim(output)}"}
    end
  end

  @doc "Insert a changelog entry with action='tag_write'."
  @spec log_change(
          Exqlite.Sqlite3.db(),
          String.t(),
          integer(),
          String.t(),
          String.t() | nil,
          String.t()
        ) :: :ok
  def log_change(db, batch_id, file_id, field, old_value, new_value) do
    Db.execute(
      db,
      """
      INSERT INTO changelog (batch_id, file_id, action, field, old_value, new_value, timestamp)
      VALUES (?1, ?2, 'tag_write', ?3, ?4, ?5, datetime('now'))
      """,
      [batch_id, file_id, field, old_value, new_value]
    )
  end

  @doc """
  Tag all matched files with their clean metadata.

  Queries files with status='matched' that have no duplicate_group, or are the
  primary of a resolved group. Primaries of unresolved groups are skipped and
  counted in `skipped_unresolved`.
  For each file, builds a metadata map from clean_* columns, calls tag_file,
  and updates status to 'tagged'.
  """
  @spec tag(Exqlite.Sqlite3.db(), keyword()) ::
          {:ok, %{tagged: non_neg_integer(), skipped_unresolved: non_neg_integer()}}
          | {:error, term()}
  def tag(db, _opts \\ []) do
    batch_id = generate_batch_id()

    {:ok, [[skipped_unresolved]]} =
      Db.query(
        db,
        """
        SELECT count(*) FROM files f
        JOIN duplicate_groups g ON f.duplicate_group_id = g.id
        WHERE f.status = 'matched' AND f.is_primary = 1 AND g.resolved = 0
        """
      )

    {:ok, rows} =
      Db.query(
        db,
        """
        SELECT id, path,
               clean_artist, clean_album_artist, clean_album, clean_title,
               clean_track_num, clean_disc_num, clean_year, clean_genre
        FROM files
        WHERE status = 'matched'
          AND (duplicate_group_id IS NULL
               OR (is_primary = 1
                   AND EXISTS (SELECT 1 FROM duplicate_groups g
                               WHERE g.id = files.duplicate_group_id AND g.resolved = 1)))
        """
      )

    tagged_count =
      rows
      |> Enum.reduce(0, fn row, acc ->
        [id, path, artist, album_artist, album, title, track, disc, year, genre] = row

        metadata =
          %{
            clean_artist: artist,
            clean_album_artist: album_artist,
            clean_album: album,
            clean_title: title,
            clean_track_num: track,
            clean_disc_num: disc,
            clean_year: year,
            clean_genre: genre
          }
          |> Enum.reject(fn {_k, v} -> is_nil(v) end)
          |> Map.new()

        case tag_file(db, id, path, batch_id, metadata) do
          :ok ->
            Db.execute(
              db,
              "UPDATE files SET status = 'tagged', tagged_at = datetime('now') WHERE id = ?1",
              [id]
            )

            acc + 1

          {:error, msg} ->
            Db.execute(
              db,
              "UPDATE files SET error_message = ?1 WHERE id = ?2",
              [msg, id]
            )

            acc
        end
      end)

    {:ok, %{tagged: tagged_count, skipped_unresolved: skipped_unresolved}}
  end

  # Convert clean_* keys to ffmpeg metadata keys
  defp metadata_to_ffmpeg(metadata) do
    mapping = Map.new(@metadata_fields)

    metadata
    |> Enum.map(fn {k, v} ->
      ffmpeg_key = Map.get(mapping, k, to_string(k))
      {ffmpeg_key, v}
    end)
    |> Map.new()
  end
end

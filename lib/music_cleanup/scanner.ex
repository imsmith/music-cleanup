defmodule MusicCleanup.Scanner do
  @moduledoc """
  Walks a directory tree, probes audio files via ffprobe, and inserts
  metadata into the database. Supports concurrency and retry of errors.
  """

  alias MusicCleanup.Db
  alias MusicCleanup.Scanner.Ffprobe
  alias MusicCleanup.Progress

  @audio_extensions ~w(.mp3 .ogg .flac .oga .opus)

  @insert_success """
  INSERT INTO files (
    path, original_path, format, size_bytes, duration_ms, bitrate,
    sample_rate, channels, raw_artist, raw_album_artist, raw_album,
    raw_title, raw_track_num, raw_disc_num, raw_year, raw_genre,
    status, scanned_at
  ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'scanned', datetime('now'))
  """

  @insert_error """
  INSERT INTO files (
    path, original_path, format, status, error_message, scanned_at
  ) VALUES (?, ?, ?, 'error', ?, datetime('now'))
  """

  @spec scan(Exqlite.Sqlite3.db(), Path.t(), keyword()) :: {:ok, non_neg_integer()}
  def scan(db, source_dir, opts \\ []) do
    retry_errors = Keyword.get(opts, :retry_errors, false)
    max_concurrency = Keyword.get(opts, :max_concurrency, 8)

    if retry_errors do
      Db.execute(db, "DELETE FROM files WHERE status = 'error'")
    end

    all_files = discover_files(source_dir)
    existing = existing_paths(db)
    new_files = Enum.reject(all_files, &MapSet.member?(existing, &1))

    progress = Progress.new("Scanning", length(new_files))

    {count, _progress} =
      new_files
      |> Task.async_stream(&probe_file/1, max_concurrency: max_concurrency, ordered: false)
      |> Enum.reduce({0, progress}, fn {:ok, result}, {n, prog} ->
        insert_result(db, result)
        prog = prog |> Progress.tick() |> Progress.report()
        {n + 1, prog}
      end)

    {:ok, count}
  end

  defp discover_files(source_dir) do
    source_dir
    |> Path.join("**/*")
    |> Path.wildcard()
    |> Enum.filter(&audio_file?/1)
  end

  defp audio_file?(path) do
    ext = path |> Path.extname() |> String.downcase()
    ext in @audio_extensions
  end

  defp existing_paths(db) do
    {:ok, rows} = Db.query(db, "SELECT original_path FROM files")
    rows |> Enum.map(&List.first/1) |> MapSet.new()
  end

  defp probe_file(path) do
    case Ffprobe.probe(path) do
      {:ok, metadata} -> {:ok, path, metadata}
      {:error, message} -> {:error, path, message}
    end
  end

  defp insert_result(db, {:ok, path, %{tags: tags, technical: tech, format: format}}) do
    params = [
      path,
      path,
      format,
      tech[:size_bytes],
      tech[:duration_ms],
      tech[:bitrate],
      tech[:sample_rate],
      tech[:channels],
      tags[:artist],
      tags[:album_artist],
      tags[:album],
      tags[:title],
      tags[:track_num],
      tags[:disc_num],
      tags[:year],
      tags[:genre]
    ]

    Db.execute(db, @insert_success, params)
  end

  defp insert_result(db, {:error, path, message}) do
    format = path |> Path.extname() |> String.trim_leading(".") |> String.downcase()
    Db.execute(db, @insert_error, [path, path, format, message])
  end
end

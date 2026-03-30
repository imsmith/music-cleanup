defmodule MusicCleanup.Db.Queries do
  @moduledoc """
  Named queries for reporting, stats, and search against the files table.
  """

  alias MusicCleanup.Db

  @doc "Count of files grouped by format."
  @spec count_by_format(Exqlite.Sqlite3.db()) :: {:ok, map()} | {:error, term()}
  def count_by_format(db) do
    with {:ok, rows} <- Db.query(db, "SELECT format, COUNT(*) FROM files GROUP BY format") do
      {:ok, Map.new(rows, fn [fmt, cnt] -> {fmt, cnt} end)}
    end
  end

  @doc "Count of files grouped by status."
  @spec count_by_status(Exqlite.Sqlite3.db()) :: {:ok, map()} | {:error, term()}
  def count_by_status(db) do
    with {:ok, rows} <- Db.query(db, "SELECT status, COUNT(*) FROM files GROUP BY status") do
      {:ok, Map.new(rows, fn [status, cnt] -> {status, cnt} end)}
    end
  end

  @doc "Tag completeness: total files and count of non-null, non-empty values per tag field."
  @spec tag_completeness(Exqlite.Sqlite3.db()) :: {:ok, map()} | {:error, term()}
  def tag_completeness(db) do
    sql = """
    SELECT
      COUNT(*) AS total,
      COUNT(CASE WHEN raw_artist IS NOT NULL AND raw_artist != '' THEN 1 END) AS has_artist,
      COUNT(CASE WHEN raw_album_artist IS NOT NULL AND raw_album_artist != '' THEN 1 END) AS has_album_artist,
      COUNT(CASE WHEN raw_album IS NOT NULL AND raw_album != '' THEN 1 END) AS has_album,
      COUNT(CASE WHEN raw_title IS NOT NULL AND raw_title != '' THEN 1 END) AS has_title,
      COUNT(CASE WHEN raw_track_num IS NOT NULL THEN 1 END) AS has_track_num,
      COUNT(CASE WHEN raw_year IS NOT NULL THEN 1 END) AS has_year
    FROM files
    """

    with {:ok, [[total, artist, album_artist, album, title, track, year]]} <- Db.query(db, sql) do
      {:ok,
       %{
         total: total,
         has_artist: artist,
         has_album_artist: album_artist,
         has_album: album,
         has_title: title,
         has_track_num: track,
         has_year: year
       }}
    end
  end

  @doc "Size statistics: total, max, min, avg, median from size_bytes where not null."
  @spec size_stats(Exqlite.Sqlite3.db()) :: {:ok, map()} | {:error, term()}
  def size_stats(db) do
    summary_sql = """
    SELECT SUM(size_bytes), MAX(size_bytes), MIN(size_bytes), AVG(size_bytes)
    FROM files WHERE size_bytes IS NOT NULL
    """

    median_sql = """
    SELECT size_bytes FROM files
    WHERE size_bytes IS NOT NULL
    ORDER BY size_bytes
    LIMIT 1
    OFFSET (SELECT COUNT(*) FROM files WHERE size_bytes IS NOT NULL) / 2
    """

    with {:ok, [[total, max, min, avg]]} <- Db.query(db, summary_sql),
         {:ok, [[median]]} <- Db.query(db, median_sql) do
      {:ok,
       %{
         total: total,
         max: max,
         min: min,
         avg: round_if_float(avg),
         median: median
       }}
    end
  end

  @doc "Duration statistics: max, min, avg, median from duration_ms where not null."
  @spec duration_stats(Exqlite.Sqlite3.db()) :: {:ok, map()} | {:error, term()}
  def duration_stats(db) do
    summary_sql = """
    SELECT MAX(duration_ms), MIN(duration_ms), AVG(duration_ms)
    FROM files WHERE duration_ms IS NOT NULL
    """

    median_sql = """
    SELECT duration_ms FROM files
    WHERE duration_ms IS NOT NULL
    ORDER BY duration_ms
    LIMIT 1
    OFFSET (SELECT COUNT(*) FROM files WHERE duration_ms IS NOT NULL) / 2
    """

    with {:ok, [[max, min, avg]]} <- Db.query(db, summary_sql),
         {:ok, [[median]]} <- Db.query(db, median_sql) do
      {:ok,
       %{
         max: max,
         min: min,
         avg: round_if_float(avg),
         median: median
       }}
    end
  end

  @doc "Count of distinct non-null artists and albums."
  @spec distinct_counts(Exqlite.Sqlite3.db()) :: {:ok, map()} | {:error, term()}
  def distinct_counts(db) do
    sql = """
    SELECT
      COUNT(DISTINCT raw_album_artist) AS artists,
      COUNT(DISTINCT raw_album) AS albums
    FROM files
    WHERE raw_album_artist IS NOT NULL OR raw_album IS NOT NULL
    """

    with {:ok, [[artists, albums]]} <- Db.query(db, sql) do
      {:ok, %{artists: artists, albums: albums}}
    end
  end

  @doc "Case-insensitive LIKE search across title, artist, album, album_artist. LIMIT 100."
  @spec search(Exqlite.Sqlite3.db(), String.t()) :: {:ok, [map()]} | {:error, term()}
  def search(db, query) do
    pattern = "%#{query}%"

    sql = """
    SELECT id, path, format, raw_artist, raw_album, raw_title, raw_year
    FROM files
    WHERE raw_title LIKE ?1 COLLATE NOCASE
       OR raw_artist LIKE ?1 COLLATE NOCASE
       OR raw_album LIKE ?1 COLLATE NOCASE
       OR raw_album_artist LIKE ?1 COLLATE NOCASE
    LIMIT 100
    """

    with {:ok, rows} <- Db.query(db, sql, [pattern]) do
      results =
        Enum.map(rows, fn [id, path, format, artist, album, title, year] ->
          %{
            id: id,
            path: path,
            format: format,
            artist: artist,
            album: album,
            title: title,
            year: year
          }
        end)

      {:ok, results}
    end
  end

  defp round_if_float(val) when is_float(val), do: round(val)
  defp round_if_float(val), do: val
end

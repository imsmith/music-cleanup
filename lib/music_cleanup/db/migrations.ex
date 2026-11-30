defmodule MusicCleanup.Db.Migrations do
  @moduledoc """
  Creates all schema tables and indexes. Idempotent via CREATE TABLE IF NOT EXISTS.
  """

  alias MusicCleanup.Db

  @doc "Run all migrations against the given database connection."
  @spec run(Exqlite.Sqlite3.db()) :: :ok | {:error, term()}
  def run(db) do
    Db.execute(db, "PRAGMA foreign_keys = ON")

    with :ok <-
           tables()
           |> Enum.concat(indexes())
           |> Enum.reduce_while(:ok, fn sql, :ok ->
             case Db.execute(db, sql) do
               :ok -> {:cont, :ok}
               {:error, _} = err -> {:halt, err}
             end
           end),
         :ok <- add_column_if_missing(db, "changelog", "table_name", "TEXT") do
      add_column_if_missing(db, "changelog", "row_id", "INTEGER")
    end
  end

  # SQLite has no ADD COLUMN IF NOT EXISTS, so check PRAGMA table_info first.
  defp add_column_if_missing(db, table, column, type) do
    case Db.query(db, "PRAGMA table_info(#{table})") do
      {:ok, rows} ->
        if Enum.any?(rows, fn [_cid, name | _] -> name == column end) do
          :ok
        else
          Db.execute(db, "ALTER TABLE #{table} ADD COLUMN #{column} #{type}")
        end

      {:error, _} = err ->
        err
    end
  end

  defp tables do
    [
      """
      CREATE TABLE IF NOT EXISTS artists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        normalized_name TEXT NOT NULL UNIQUE,
        mbid_artist TEXT,
        canonical_name TEXT,
        status TEXT DEFAULT 'pending',
        resolved_at TEXT
      )
      """,
      """
      CREATE TABLE IF NOT EXISTS duplicate_groups (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        fingerprint TEXT NOT NULL,
        acoustid TEXT,
        mbid_recording TEXT,
        canonical_title TEXT,
        canonical_artist TEXT,
        file_count INTEGER DEFAULT 0,
        primary_file_id INTEGER REFERENCES files(id),
        resolved BOOLEAN DEFAULT 0,
        created_at TEXT
      )
      """,
      """
      CREATE TABLE IF NOT EXISTS files (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        path TEXT NOT NULL,
        original_path TEXT NOT NULL,
        format TEXT NOT NULL,
        size_bytes INTEGER,
        duration_ms INTEGER,
        bitrate INTEGER,
        sample_rate INTEGER,
        channels INTEGER,
        raw_artist TEXT,
        raw_album_artist TEXT,
        raw_album TEXT,
        raw_title TEXT,
        raw_track_num INTEGER,
        raw_disc_num INTEGER,
        raw_year INTEGER,
        raw_genre TEXT,
        artist_id INTEGER REFERENCES artists(id),
        fingerprint TEXT,
        fingerprint_duration INTEGER,
        acoustid TEXT,
        mbid_recording TEXT,
        mbid_release TEXT,
        mbid_release_group TEXT,
        clean_artist TEXT,
        clean_album_artist TEXT,
        clean_album TEXT,
        clean_title TEXT,
        clean_track_num INTEGER,
        clean_disc_num INTEGER,
        clean_year INTEGER,
        clean_date TEXT,
        us_release_date TEXT,
        clean_genre TEXT,
        edition TEXT,
        slug TEXT,
        duplicate_group_id INTEGER REFERENCES duplicate_groups(id),
        is_primary BOOLEAN DEFAULT 0,
        status TEXT DEFAULT 'unscanned',
        confidence REAL,
        needs_review BOOLEAN DEFAULT 0,
        review_notes TEXT,
        error_message TEXT,
        scanned_at TEXT,
        fingerprinted_at TEXT,
        matched_at TEXT,
        tagged_at TEXT,
        organized_at TEXT
      )
      """,
      """
      CREATE TABLE IF NOT EXISTS artist_aliases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        artist_id INTEGER REFERENCES artists(id),
        raw_name TEXT NOT NULL UNIQUE,
        source TEXT DEFAULT 'tag'
      )
      """,
      """
      CREATE TABLE IF NOT EXISTS artist_candidates (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        artist_id INTEGER REFERENCES artists(id),
        mbid_artist TEXT NOT NULL,
        candidate_name TEXT NOT NULL,
        score INTEGER,
        disambiguation TEXT,
        selected BOOLEAN DEFAULT 0
      )
      """,
      """
      CREATE TABLE IF NOT EXISTS artist_discography (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        mbid_artist TEXT NOT NULL,
        artist_name TEXT NOT NULL,
        mbid_release_group TEXT NOT NULL,
        release_group_title TEXT NOT NULL,
        release_group_type TEXT NOT NULL,
        secondary_types TEXT,
        first_release_date TEXT,
        fetched_at TEXT
      )
      """,
      """
      CREATE TABLE IF NOT EXISTS album_memberships (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        file_id INTEGER REFERENCES files(id),
        album_artist TEXT NOT NULL,
        album_name TEXT NOT NULL,
        album_year INTEGER,
        edition TEXT,
        album_type TEXT DEFAULT 'artist',
        is_original BOOLEAN DEFAULT 0,
        track_number INTEGER,
        disc_number INTEGER DEFAULT 1,
        mbid_release TEXT,
        source TEXT,
        needs_review BOOLEAN DEFAULT 0,
        review_reason TEXT
      )
      """,
      """
      CREATE TABLE IF NOT EXISTS changelog (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        batch_id TEXT NOT NULL,
        file_id INTEGER REFERENCES files(id),
        action TEXT,
        field TEXT,
        old_value TEXT,
        new_value TEXT,
        timestamp TEXT
      )
      """,
      """
      CREATE TABLE IF NOT EXISTS file_candidates (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        file_id INTEGER REFERENCES files(id),
        source TEXT,
        mbid_recording TEXT,
        mbid_release TEXT,
        mbid_release_group TEXT,
        title TEXT,
        artist_credit TEXT,
        release_title TEXT,
        release_date TEXT,
        score REAL,
        rank INTEGER,
        selected BOOLEAN DEFAULT 0,
        created_at TEXT
      )
      """
    ]
  end

  defp indexes do
    [
      "CREATE INDEX IF NOT EXISTS idx_files_artist_id ON files(artist_id)",
      "CREATE INDEX IF NOT EXISTS idx_files_fingerprint ON files(fingerprint)",
      "CREATE INDEX IF NOT EXISTS idx_files_acoustid ON files(acoustid)",
      "CREATE INDEX IF NOT EXISTS idx_files_mbid_recording ON files(mbid_recording)",
      "CREATE INDEX IF NOT EXISTS idx_files_status ON files(status)",
      "CREATE INDEX IF NOT EXISTS idx_files_duplicate_group_id ON files(duplicate_group_id)",
      "CREATE INDEX IF NOT EXISTS idx_files_clean_date ON files(clean_date)",
      "CREATE INDEX IF NOT EXISTS idx_files_us_release_date ON files(us_release_date)",
      # Review.Queries.next_artist counts files per artist by raw name.
      "CREATE INDEX IF NOT EXISTS idx_files_raw_artist ON files(raw_artist)",
      "CREATE INDEX IF NOT EXISTS idx_files_raw_album_artist ON files(raw_album_artist)",
      "CREATE INDEX IF NOT EXISTS idx_artists_status ON artists(status)",
      "CREATE INDEX IF NOT EXISTS idx_artist_aliases_artist_id ON artist_aliases(artist_id)",
      "CREATE INDEX IF NOT EXISTS idx_artist_candidates_artist_id ON artist_candidates(artist_id)",
      "CREATE INDEX IF NOT EXISTS idx_artist_discography_mbid_artist ON artist_discography(mbid_artist)",
      "CREATE INDEX IF NOT EXISTS idx_artist_discography_mbid_release_group ON artist_discography(mbid_release_group)",
      "CREATE INDEX IF NOT EXISTS idx_duplicate_groups_fingerprint ON duplicate_groups(fingerprint)",
      "CREATE INDEX IF NOT EXISTS idx_album_memberships_file_id ON album_memberships(file_id)",
      "CREATE INDEX IF NOT EXISTS idx_album_memberships_album ON album_memberships(album_artist, album_name)",
      "CREATE INDEX IF NOT EXISTS idx_album_memberships_album_type ON album_memberships(album_type)",
      "CREATE INDEX IF NOT EXISTS idx_changelog_batch_id ON changelog(batch_id)",
      "CREATE INDEX IF NOT EXISTS idx_file_candidates_file_id ON file_candidates(file_id)"
    ]
  end
end

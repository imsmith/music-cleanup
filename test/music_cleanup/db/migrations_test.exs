defmodule MusicCleanup.Db.MigrationsTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias MusicCleanup.Db
  alias MusicCleanup.Db.Migrations

  setup do
    {:ok, db} = Db.open(":memory:")
    :ok = Migrations.run(db)
    on_exit(fn -> Db.close(db) end)
    %{db: db}
  end

  describe "table existence" do
    for table <- ~w(files artists artist_aliases artist_candidates artist_discography
                    duplicate_groups album_memberships changelog) do
      test "#{table} table exists", %{db: db} do
        {:ok, rows} =
          Db.query(db, "SELECT name FROM sqlite_master WHERE type='table' AND name=?", [
            unquote(table)
          ])

        assert rows == [[unquote(table)]]
      end
    end
  end

  describe "files table" do
    test "insert and query a file row", %{db: db} do
      :ok =
        Db.execute(
          db,
          """
          INSERT INTO files (path, original_path, format, status)
          VALUES (?, ?, ?, ?)
          """,
          ["/music/song.flac", "/orig/song.flac", "flac", "unscanned"]
        )

      {:ok, [[id, path, format, status]]} =
        Db.query(db, "SELECT id, path, format, status FROM files WHERE path = ?", [
          "/music/song.flac"
        ])

      assert is_integer(id)
      assert path == "/music/song.flac"
      assert format == "flac"
      assert status == "unscanned"
    end

    test "status defaults to unscanned", %{db: db} do
      :ok =
        Db.execute(
          db,
          """
          INSERT INTO files (path, original_path, format) VALUES (?, ?, ?)
          """,
          ["/a.flac", "/a.flac", "flac"]
        )

      {:ok, [["unscanned"]]} =
        Db.query(db, "SELECT status FROM files WHERE path = ?", ["/a.flac"])
    end
  end

  describe "artists uniqueness" do
    test "normalized_name must be unique", %{db: db} do
      :ok = Db.execute(db, "INSERT INTO artists (normalized_name) VALUES (?)", ["radiohead"])

      assert {:error, _} =
               Db.execute(db, "INSERT INTO artists (normalized_name) VALUES (?)", ["radiohead"])
    end
  end

  describe "artist_aliases uniqueness" do
    test "raw_name must be unique", %{db: db} do
      :ok = Db.execute(db, "INSERT INTO artists (normalized_name) VALUES (?)", ["radiohead"])

      {:ok, [[artist_id]]} =
        Db.query(db, "SELECT id FROM artists WHERE normalized_name = ?", ["radiohead"])

      :ok =
        Db.execute(db, "INSERT INTO artist_aliases (artist_id, raw_name) VALUES (?, ?)", [
          artist_id,
          "Radiohead"
        ])

      assert {:error, _} =
               Db.execute(db, "INSERT INTO artist_aliases (artist_id, raw_name) VALUES (?, ?)", [
                 artist_id,
                 "Radiohead"
               ])
    end
  end

  describe "idempotent migrations" do
    test "running migrations twice succeeds", %{db: db} do
      assert :ok = Migrations.run(db)
      assert :ok = Migrations.run(db)
    end
  end

  describe "review tool schema" do
    test "creates file_candidates with expected columns", %{db: db} do
      {:ok, rows} = Db.query(db, "PRAGMA table_info(file_candidates)")
      names = Enum.map(rows, fn [_, name | _] -> name end)

      assert "mbid_recording" in names and "rank" in names and "selected" in names
    end

    test "indexes the raw artist columns", %{db: db} do
      {:ok, rows} =
        Db.query(
          db,
          "SELECT name FROM sqlite_master WHERE type='index' AND name LIKE 'idx_files_raw_%' ORDER BY name"
        )

      assert rows == [["idx_files_raw_album_artist"], ["idx_files_raw_artist"]]
    end

    test "creates idx_file_candidates_file_id", %{db: db} do
      {:ok, rows} =
        Db.query(db, "SELECT name FROM sqlite_master WHERE type='index' AND name=?", [
          "idx_file_candidates_file_id"
        ])

      assert rows == [["idx_file_candidates_file_id"]]
    end

    test "adds table_name and row_id to changelog, idempotently", %{db: db} do
      :ok = Migrations.run(db)
      {:ok, rows} = Db.query(db, "PRAGMA table_info(changelog)")
      names = Enum.map(rows, fn [_, name | _] -> name end)

      assert "table_name" in names and "row_id" in names
    end

    test "upgrades a pre-existing changelog that lacks the new columns" do
      {:ok, db} = Db.open(":memory:")
      on_exit(fn -> Db.close(db) end)

      :ok =
        Db.execute(db, """
        CREATE TABLE changelog (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          batch_id TEXT NOT NULL,
          file_id INTEGER,
          action TEXT,
          field TEXT,
          old_value TEXT,
          new_value TEXT,
          timestamp TEXT
        )
        """)

      :ok = Migrations.run(db)
      {:ok, rows} = Db.query(db, "PRAGMA table_info(changelog)")
      names = Enum.map(rows, fn [_, name | _] -> name end)

      assert "table_name" in names and "row_id" in names
    end
  end
end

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
end

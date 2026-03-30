defmodule MusicCleanup.DeduplicatorTest do
  @moduledoc false
  use ExUnit.Case, async: false

  alias MusicCleanup.{Db, Deduplicator}
  alias MusicCleanup.Db.Migrations

  setup do
    {:ok, db} = Db.open(":memory:")
    Migrations.run(db)

    on_exit(fn -> Db.close(db) end)

    %{db: db}
  end

  defp insert_file(db, attrs) do
    defaults = %{
      path: "/music/track.mp3",
      original_path: "/music/track.mp3",
      format: "mp3",
      bitrate: 128,
      acoustid: nil,
      status: "matched"
    }

    a = Map.merge(defaults, attrs)

    :ok =
      Db.execute(
        db,
        """
        INSERT INTO files (path, original_path, format, bitrate, acoustid, status)
        VALUES (?, ?, ?, ?, ?, ?)
        """,
        [a.path, a.original_path, a.format, a.bitrate, a.acoustid, a.status]
      )

    {:ok, [[id]]} = Db.query(db, "SELECT last_insert_rowid()")
    id
  end

  # --- group_by_acoustid ---

  test "group_by_acoustid groups files with same acoustid", %{db: db} do
    insert_file(db, %{acoustid: "acid-1", path: "/a.mp3", original_path: "/a.mp3"})
    insert_file(db, %{acoustid: "acid-1", path: "/b.mp3", original_path: "/b.mp3"})

    groups = Deduplicator.group_by_acoustid(db)
    assert length(groups) == 1
    assert hd(groups).acoustid == "acid-1"
    assert length(hd(groups).file_ids) == 2
  end

  test "group_by_acoustid ignores nil acoustid", %{db: db} do
    insert_file(db, %{acoustid: nil, path: "/a.mp3", original_path: "/a.mp3"})
    insert_file(db, %{acoustid: nil, path: "/b.mp3", original_path: "/b.mp3"})

    assert Deduplicator.group_by_acoustid(db) == []
  end

  test "group_by_acoustid ignores single-file groups", %{db: db} do
    insert_file(db, %{acoustid: "acid-solo", path: "/a.mp3", original_path: "/a.mp3"})

    assert Deduplicator.group_by_acoustid(db) == []
  end

  # --- pick_primary ---

  test "pick_primary prefers flac over mp3", %{db: db} do
    mp3_id = insert_file(db, %{format: "mp3", bitrate: 320})
    flac_id = insert_file(db, %{format: "flac", bitrate: 1411})

    assert Deduplicator.pick_primary(db, [mp3_id, flac_id]) == flac_id
  end

  test "pick_primary prefers higher bitrate within same format", %{db: db} do
    low_id = insert_file(db, %{format: "mp3", bitrate: 128})
    high_id = insert_file(db, %{format: "mp3", bitrate: 320})

    assert Deduplicator.pick_primary(db, [low_id, high_id]) == high_id
  end

  test "pick_primary prefers ogg over mp3", %{db: db} do
    mp3_id = insert_file(db, %{format: "mp3", bitrate: 320})
    ogg_id = insert_file(db, %{format: "ogg", bitrate: 192})

    assert Deduplicator.pick_primary(db, [mp3_id, ogg_id]) == ogg_id
  end

  # --- dedup ---

  test "dedup creates groups and marks primaries", %{db: db} do
    id1 =
      insert_file(db, %{
        acoustid: "acid-1",
        format: "mp3",
        bitrate: 128,
        path: "/a.mp3",
        original_path: "/a.mp3"
      })

    id2 =
      insert_file(db, %{
        acoustid: "acid-1",
        format: "flac",
        bitrate: 1411,
        path: "/b.flac",
        original_path: "/b.flac"
      })

    assert {:ok, 1} = Deduplicator.dedup(db)

    {:ok, [[group_id, is_primary]]} =
      Db.query(db, "SELECT duplicate_group_id, is_primary FROM files WHERE id = ?", [id2])

    assert group_id != nil
    assert is_primary == 1

    {:ok, [[_, not_primary]]} =
      Db.query(db, "SELECT duplicate_group_id, is_primary FROM files WHERE id = ?", [id1])

    assert not_primary == 0
  end

  test "dedup is idempotent", %{db: db} do
    insert_file(db, %{
      acoustid: "acid-1",
      format: "mp3",
      bitrate: 128,
      path: "/a.mp3",
      original_path: "/a.mp3"
    })

    insert_file(db, %{
      acoustid: "acid-1",
      format: "flac",
      bitrate: 1411,
      path: "/b.flac",
      original_path: "/b.flac"
    })

    assert {:ok, 1} = Deduplicator.dedup(db)
    assert {:ok, 0} = Deduplicator.dedup(db)
  end

  test "dedup merges album memberships from non-primary to primary", %{db: db} do
    id1 =
      insert_file(db, %{
        acoustid: "acid-1",
        format: "mp3",
        bitrate: 128,
        path: "/a.mp3",
        original_path: "/a.mp3"
      })

    id2 =
      insert_file(db, %{
        acoustid: "acid-1",
        format: "flac",
        bitrate: 1411,
        path: "/b.flac",
        original_path: "/b.flac"
      })

    # Add membership to non-primary (mp3)
    :ok =
      Db.execute(
        db,
        "INSERT INTO album_memberships (file_id, album_artist, album_name) VALUES (?, ?, ?)",
        [id1, "Artist A", "Album X"]
      )

    # Add different membership to primary (flac)
    :ok =
      Db.execute(
        db,
        "INSERT INTO album_memberships (file_id, album_artist, album_name) VALUES (?, ?, ?)",
        [id2, "Artist A", "Album Y"]
      )

    assert {:ok, 1} = Deduplicator.dedup(db)

    # Primary should now have both memberships
    {:ok, rows} =
      Db.query(
        db,
        "SELECT album_name FROM album_memberships WHERE file_id = ? ORDER BY album_name",
        [id2]
      )

    album_names = Enum.map(rows, fn [name] -> name end)
    assert "Album X" in album_names
    assert "Album Y" in album_names
  end

  test "dedup does not duplicate existing album memberships on primary", %{db: db} do
    id1 =
      insert_file(db, %{
        acoustid: "acid-1",
        format: "mp3",
        bitrate: 128,
        path: "/a.mp3",
        original_path: "/a.mp3"
      })

    id2 =
      insert_file(db, %{
        acoustid: "acid-1",
        format: "flac",
        bitrate: 1411,
        path: "/b.flac",
        original_path: "/b.flac"
      })

    # Same album on both files
    :ok =
      Db.execute(
        db,
        "INSERT INTO album_memberships (file_id, album_artist, album_name) VALUES (?, ?, ?)",
        [id1, "Artist A", "Album X"]
      )

    :ok =
      Db.execute(
        db,
        "INSERT INTO album_memberships (file_id, album_artist, album_name) VALUES (?, ?, ?)",
        [id2, "Artist A", "Album X"]
      )

    assert {:ok, 1} = Deduplicator.dedup(db)

    {:ok, rows} =
      Db.query(
        db,
        "SELECT COUNT(*) FROM album_memberships WHERE file_id = ? AND album_artist = ? AND album_name = ?",
        [id2, "Artist A", "Album X"]
      )

    assert rows == [[1]]
  end
end

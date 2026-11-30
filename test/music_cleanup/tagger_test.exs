defmodule MusicCleanup.TaggerTest do
  @moduledoc false
  use ExUnit.Case, async: false

  alias MusicCleanup.{Db, Tagger}
  alias MusicCleanup.Db.Migrations
  alias MusicCleanup.Scanner.Ffprobe

  @fixtures_dir Path.join([__DIR__, "..", "support", "fixtures"])

  setup do
    {:ok, db} = Db.open(":memory:")
    Migrations.run(db)
    %{db: db}
  end

  describe "generate_batch_id/0" do
    test "returns a valid UUID v4 format" do
      id = Tagger.generate_batch_id()
      assert String.length(id) == 36

      assert Regex.match?(
               ~r/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/,
               id
             )
    end

    test "returns unique values on each call" do
      ids = for _ <- 1..10, do: Tagger.generate_batch_id()
      assert length(Enum.uniq(ids)) == 10
    end
  end

  describe "build_ffmpeg_args/3" do
    test "includes metadata flags and skips nil values" do
      args =
        Tagger.build_ffmpeg_args("in.flac", "out.flac", %{
          "artist" => "Bob",
          "album" => nil,
          "title" => "Song"
        })

      assert List.first(args) == "-y"
      assert "-i" in args
      assert "in.flac" in args
      assert "-codec" in args
      assert "copy" in args
      assert List.last(args) == "out.flac"

      # Should have artist and title metadata, not album (nil)
      meta_pairs =
        args |> Enum.chunk_every(2, 1, :discard) |> Enum.filter(fn [a, _] -> a == "-metadata" end)

      meta_values = Enum.map(meta_pairs, fn [_, v] -> v end)

      assert "artist=Bob" in meta_values
      assert "title=Song" in meta_values
      refute Enum.any?(meta_values, &String.starts_with?(&1, "album="))
    end
  end

  describe "log_change/6" do
    test "inserts a changelog entry correctly", %{db: db} do
      batch_id = Tagger.generate_batch_id()

      # Insert a dummy file row first
      Db.execute(
        db,
        "INSERT INTO files (id, path, original_path, format, status) VALUES (1, '/tmp/x.flac', '/tmp/x.flac', 'flac', 'matched')"
      )

      :ok = Tagger.log_change(db, batch_id, 1, "artist", "Old Artist", "New Artist")

      {:ok, rows} =
        Db.query(
          db,
          "SELECT batch_id, file_id, action, field, old_value, new_value FROM changelog"
        )

      assert length(rows) == 1
      [row] = rows
      assert row == [batch_id, 1, "tag_write", "artist", "Old Artist", "New Artist"]
    end
  end

  describe "tag_file/5" do
    @tag :tmp_dir
    test "writes metadata to a FLAC file and verifies with ffprobe", %{db: db, tmp_dir: tmp_dir} do
      # Copy fixture to temp dir
      src = Path.join(@fixtures_dir, "tagged.flac")
      dest = Path.join(tmp_dir, "tagged.flac")
      File.cp!(src, dest)

      # Insert file row
      Db.execute(
        db,
        "INSERT INTO files (id, path, original_path, format, status) VALUES (1, ?1, ?1, 'flac', 'matched')",
        [dest]
      )

      batch_id = Tagger.generate_batch_id()
      metadata = %{clean_artist: "New Artist", clean_title: "New Title", clean_album: "New Album"}

      assert :ok = Tagger.tag_file(db, 1, dest, batch_id, metadata)

      # Verify metadata was written via ffprobe
      {:ok, probed} = Ffprobe.probe(dest)
      tags = probed.tags

      assert tags[:artist] == "New Artist"
      assert tags[:title] == "New Title"
      assert tags[:album] == "New Album"

      # Verify changelog entries were created
      {:ok, changelog_rows} =
        Db.query(db, "SELECT field, new_value FROM changelog ORDER BY field")

      fields = Enum.map(changelog_rows, &List.first/1)
      assert "clean_artist" in fields
      assert "clean_title" in fields
      assert "clean_album" in fields
    end
  end

  describe "tag/2" do
    @tag :tmp_dir
    test "tags matched files and updates status", %{db: db, tmp_dir: tmp_dir} do
      # Copy fixture
      src = Path.join(@fixtures_dir, "tagged.flac")
      dest = Path.join(tmp_dir, "tagged.flac")
      File.cp!(src, dest)

      # Insert a matched file with clean metadata, no duplicate group
      Db.execute(
        db,
        """
        INSERT INTO files (id, path, original_path, format, status, clean_artist, clean_title, clean_album)
        VALUES (1, ?1, ?1, 'flac', 'matched', 'Tagged Artist', 'Tagged Title', 'Tagged Album')
        """,
        [dest]
      )

      assert {:ok, %{tagged: 1, skipped_unresolved: 0}} = Tagger.tag(db, [])

      {:ok, [[status]]} = Db.query(db, "SELECT status FROM files WHERE id = 1")
      assert status == "tagged"
    end

    @tag :tmp_dir
    test "gates on resolved duplicate groups and reports skips", %{db: db, tmp_dir: tmp_dir} do
      Db.execute(
        db,
        "INSERT INTO duplicate_groups (id, fingerprint, resolved) VALUES (1, 'a', 1), (2, 'b', 0)",
        []
      )

      for {id, group, primary} <- [{1, 1, 1}, {2, 2, 1}, {3, nil, 0}] do
        dest = Path.join(tmp_dir, "f#{id}.flac")
        File.cp!(Path.join(@fixtures_dir, "tagged.flac"), dest)

        Db.execute(
          db,
          """
          INSERT INTO files (id, path, original_path, format, status, duplicate_group_id, is_primary,
                             clean_artist, clean_title, clean_album)
          VALUES (?1, ?2, ?2, 'flac', 'matched', ?3, ?4, 'A', 'T', 'Al')
          """,
          [id, dest, group, primary]
        )
      end

      assert {:ok, %{tagged: 2, skipped_unresolved: 1}} = Tagger.tag(db)

      {:ok, [[status, tagged_at]]} =
        Db.query(db, "SELECT status, tagged_at FROM files WHERE id = 2")

      assert status == "matched"
      assert tagged_at == nil
    end
  end
end

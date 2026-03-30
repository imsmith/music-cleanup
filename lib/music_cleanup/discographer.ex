defmodule MusicCleanup.Discographer do
  @moduledoc """
  Artist resolution and discography cache builder.

  Extracts distinct artists from file metadata, resolves them against
  MusicBrainz, and fetches discographies for resolved artists.
  """

  alias MusicCleanup.Db

  @doc """
  Query files table for all distinct raw_artist and raw_album_artist values.
  Groups by normalized name.

  Returns a list of maps: `[%{normalized: "pink floyd", raw_names: ["Pink Floyd", ...]}]`
  """
  @spec extract_artists(Exqlite.Sqlite3.db()) :: [map()]
  def extract_artists(db) do
    sql = """
    SELECT raw_artist FROM files WHERE raw_artist IS NOT NULL AND raw_artist != ''
    UNION
    SELECT raw_album_artist FROM files WHERE raw_album_artist IS NOT NULL AND raw_album_artist != ''
    """

    {:ok, rows} = Db.query(db, sql)

    rows
    |> List.flatten()
    |> Enum.group_by(&normalize_artist_name/1)
    |> Enum.map(fn {normalized, raw_names} ->
      %{normalized: normalized, raw_names: Enum.uniq(raw_names)}
    end)
  end

  @doc """
  Normalize an artist name: lowercase, trim, collapse internal whitespace.
  Returns nil for nil input.
  """
  @spec normalize_artist_name(String.t() | nil) :: String.t() | nil
  def normalize_artist_name(nil), do: nil

  def normalize_artist_name(name) do
    name
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/\s+/, " ")
  end

  @doc """
  Populate the artists and artist_aliases tables from extracted artist data.
  """
  @spec populate_artists_table(Exqlite.Sqlite3.db(), [map()]) :: :ok
  def populate_artists_table(db, artists) do
    Enum.each(artists, fn %{normalized: normalized, raw_names: raw_names} ->
      Db.execute(db, "INSERT OR IGNORE INTO artists (normalized_name) VALUES (?1)", [normalized])

      {:ok, [[artist_id]]} =
        Db.query(db, "SELECT id FROM artists WHERE normalized_name = ?1", [normalized])

      Enum.each(raw_names, fn raw_name ->
        Db.execute(
          db,
          "INSERT OR IGNORE INTO artist_aliases (artist_id, raw_name) VALUES (?1, ?2)",
          [artist_id, raw_name]
        )
      end)
    end)
  end

  @doc """
  Resolve pending artists against MusicBrainz.

  For each pending artist, searches using a raw alias name. If the top result
  has score >= 90, auto-resolves. Otherwise saves candidates. If no results,
  marks as unresolvable.
  """
  @spec resolve_artists(Exqlite.Sqlite3.db()) :: :ok
  def resolve_artists(db) do
    {:ok, pending} =
      Db.query(db, "SELECT id, normalized_name FROM artists WHERE status = 'pending'")

    impl = MusicCleanup.MusicBrainz.impl()

    Enum.each(pending, fn [artist_id, normalized_name] ->
      search_names = search_names_for(db, artist_id, normalized_name)

      case search_until_found(impl, search_names) do
        {:ok, []} ->
          Db.execute(db, "UPDATE artists SET status = 'unresolvable' WHERE id = ?1", [artist_id])

        {:ok, [%{score: score} = top | _rest] = candidates} when score >= 90 ->
          Db.execute(
            db,
            """
            UPDATE artists
            SET mbid_artist = ?1, canonical_name = ?2, status = 'resolved',
                resolved_at = datetime('now')
            WHERE id = ?3
            """,
            [top.mbid, top.name, artist_id]
          )

          save_candidates(db, artist_id, candidates)

        {:ok, candidates} ->
          save_candidates(db, artist_id, candidates)

        {:error, _} ->
          :ok
      end
    end)
  end

  @doc """
  Fetch discographies for resolved artists that have an mbid_artist.
  Skips artists whose discography has already been fetched.
  """
  @spec fetch_discographies(Exqlite.Sqlite3.db()) :: :ok
  def fetch_discographies(db) do
    {:ok, resolved} =
      Db.query(
        db,
        """
        SELECT id, mbid_artist, canonical_name FROM artists
        WHERE status = 'resolved' AND mbid_artist IS NOT NULL
        """
      )

    impl = MusicCleanup.MusicBrainz.impl()

    Enum.each(resolved, fn [_artist_id, mbid, artist_name] ->
      {:ok, existing} =
        Db.query(
          db,
          "SELECT COUNT(*) FROM artist_discography WHERE mbid_artist = ?1",
          [mbid]
        )

      already_fetched = match?([[n]] when n > 0, existing)

      unless already_fetched do
        case impl.artist_discography(mbid) do
          {:ok, releases} ->
            Enum.each(releases, fn release ->
              secondary = (Map.get(release, :secondary_types) || []) |> Enum.join(", ")

              Db.execute(
                db,
                """
                INSERT INTO artist_discography
                  (mbid_artist, artist_name, mbid_release_group, release_group_title,
                   release_group_type, secondary_types, first_release_date, fetched_at)
                VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, datetime('now'))
                """,
                [
                  mbid,
                  artist_name,
                  release.mbid_release_group,
                  release.title,
                  release.primary_type,
                  secondary,
                  release.first_release_date
                ]
              )
            end)

          {:error, _} ->
            :ok
        end
      end
    end)
  end

  @doc """
  Link files to artists via the artist_aliases table.
  Updates files.artist_id based on matching raw_album_artist or raw_artist.
  """
  @spec link_files_to_artists(Exqlite.Sqlite3.db()) :: :ok
  def link_files_to_artists(db) do
    Db.execute(
      db,
      """
      UPDATE files SET artist_id = (
        SELECT aa.artist_id FROM artist_aliases aa
        WHERE aa.raw_name = files.raw_album_artist
           OR aa.raw_name = files.raw_artist
        LIMIT 1
      )
      WHERE artist_id IS NULL
        AND (raw_album_artist IS NOT NULL OR raw_artist IS NOT NULL)
      """
    )

    :ok
  end

  # Collect all alias names to try searching MusicBrainz, plus the normalized name as fallback.
  defp search_names_for(db, artist_id, normalized_name) do
    case Db.query(db, "SELECT raw_name FROM artist_aliases WHERE artist_id = ?1", [artist_id]) do
      {:ok, rows} when rows != [] -> List.flatten(rows) ++ [normalized_name]
      _ -> [normalized_name]
    end
    |> Enum.uniq()
  end

  # Try each search name until we get a non-empty result.
  defp search_until_found(_impl, []), do: {:ok, []}

  defp search_until_found(impl, [name | rest]) do
    case impl.search_artist(name) do
      {:ok, []} -> search_until_found(impl, rest)
      result -> result
    end
  end

  defp save_candidates(db, artist_id, candidates) do
    Enum.each(candidates, fn candidate ->
      Db.execute(
        db,
        """
        INSERT OR IGNORE INTO artist_candidates
          (artist_id, mbid_artist, candidate_name, score, disambiguation)
        VALUES (?1, ?2, ?3, ?4, ?5)
        """,
        [
          artist_id,
          candidate.mbid,
          candidate.name,
          candidate.score,
          candidate[:disambiguation]
        ]
      )
    end)
  end
end

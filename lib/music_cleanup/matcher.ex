defmodule MusicCleanup.Matcher do
  @moduledoc """
  Core identification module. Resolves fingerprinted files to MusicBrainz
  recordings and releases, ranks album memberships, and updates file metadata.
  """

  alias MusicCleanup.Db

  @query_fingerprinted """
  SELECT id, fingerprint, fingerprint_duration FROM files
  WHERE status = 'fingerprinted'
  """

  @update_matched """
  UPDATE files
  SET clean_artist = ?1, clean_album_artist = ?2, clean_title = ?3,
      mbid_recording = ?4, mbid_release = ?5, mbid_release_group = ?6,
      us_release_date = ?7, status = 'matched', matched_at = datetime('now')
  WHERE id = ?8
  """

  @update_unidentifiable """
  UPDATE files
  SET status = 'unidentifiable', needs_review = 1
  WHERE id = ?
  """

  @insert_membership """
  INSERT INTO album_memberships
    (file_id, album_artist, album_name, album_year, album_type, is_original,
     mbid_release, source)
  VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, 'musicbrainz')
  """

  @doc """
  Identify fingerprinted files via AcoustID + MusicBrainz lookup.

  For each file: AcoustID lookup -> MusicBrainz metadata -> rank releases ->
  create album memberships. Updates file with clean metadata + status='matched'.
  Unidentifiable files get status='unidentifiable', needs_review=1.
  """
  @spec identify(Exqlite.Sqlite3.db(), keyword()) :: {:ok, non_neg_integer()}
  def identify(db, _opts \\ []) do
    acoustid = MusicCleanup.AcoustID.impl()
    musicbrainz = MusicCleanup.MusicBrainz.impl()
    wikidata = MusicCleanup.Wikidata.impl()

    {:ok, rows} = Db.query(db, @query_fingerprinted)

    count =
      Enum.reduce(rows, 0, fn [id, fingerprint, duration], acc ->
        case identify_file(db, id, fingerprint, duration, acoustid, musicbrainz, wikidata) do
          :ok -> acc + 1
          :unidentifiable -> acc + 1
        end
      end)

    {:ok, count}
  end

  defp identify_file(db, file_id, fingerprint, duration, acoustid, musicbrainz, wikidata) do
    with {:ok, results} when results != [] <- acoustid.lookup(fingerprint, duration),
         %{recordings: [first_recording | _]} <- best_acoustid_result(results),
         recording_mbid <- first_recording.mbid,
         {:ok, metadata} <- musicbrainz.recording_metadata(recording_mbid),
         {:ok, releases} when releases != [] <- musicbrainz.recording_releases(recording_mbid) do
      ranked = rank_releases(releases)
      original = List.first(ranked)

      us_date = resolve_us_date(original, wikidata)

      Db.execute(db, @update_matched, [
        metadata.artist_credit,
        metadata.artist_credit,
        metadata.title,
        recording_mbid,
        original.mbid_release,
        original.mbid_release_group,
        us_date,
        file_id
      ])

      create_album_memberships(db, file_id, ranked, metadata)
      :ok
    else
      _ ->
        Db.execute(db, @update_unidentifiable, [file_id])
        :unidentifiable
    end
  end

  defp best_acoustid_result(results) do
    results
    |> Enum.filter(fn r -> r.recordings != [] end)
    |> Enum.sort_by(& &1.score, :desc)
    |> List.first()
  end

  defp resolve_us_date(release, wikidata) do
    case Map.get(release, :us_release_date) do
      nil ->
        case wikidata.us_release_date(release.mbid_release_group) do
          {:ok, date} -> date
          _ -> nil
        end

      date ->
        date
    end
  end

  defp create_album_memberships(db, file_id, ranked_releases, metadata) do
    ranked_releases
    |> Enum.with_index()
    |> Enum.each(fn {release, idx} ->
      is_original = if idx == 0, do: 1, else: 0
      album_type = classify_album_type(release)
      year = extract_year(release.first_release_date)

      Db.execute(db, @insert_membership, [
        file_id,
        metadata.artist_credit,
        release.release_group_title || release.release_title,
        year,
        album_type,
        is_original,
        release.mbid_release
      ])
    end)
  end

  defp extract_year(nil), do: nil

  defp extract_year(date) when is_binary(date) do
    case String.split(date, "-") do
      [year | _] ->
        case Integer.parse(year) do
          {y, _} -> y
          :error -> nil
        end

      _ ->
        nil
    end
  end

  @doc """
  Rank releases by tier then date.

  - Tier 1: Album, no secondary types
  - Tier 2: Single or EP
  - Tier 3: Album + Live/Remix/other secondary
  - Tier 4: Album + Compilation
  - Within tier, sort by first_release_date ascending, nil dates last
  """
  @spec rank_releases([map()]) :: [map()]
  def rank_releases(releases) do
    Enum.sort_by(releases, fn release ->
      tier = release_tier(release)
      date = Map.get(release, :first_release_date) || "9999"
      {tier, date}
    end)
  end

  @doc """
  Return a tier (1-4) for a release based on primary_type and secondary_types.

  - 1: Album with no secondary types
  - 2: Single or EP
  - 3: Album with secondary types (Live, Remix, etc.) but not Compilation
  - 4: Album with Compilation
  """
  @spec release_tier(map()) :: 1 | 2 | 3 | 4
  def release_tier(%{primary_type: primary} = release) do
    secondary = Map.get(release, :secondary_types) || []

    case {primary, secondary} do
      {"Album", []} ->
        1

      {"Single", _} ->
        2

      {"EP", _} ->
        2

      {"Album", types} ->
        if "Compilation" in types, do: 4, else: 3

      _ ->
        3
    end
  end

  @doc """
  Map secondary types to filesystem album types.

  - "Soundtrack" -> "soundtrack"
  - "Compilation" -> "compilation"
  - "Mixtape/Street" or "DJ-mix" -> "mix-tape"
  - Everything else -> "artist"
  """
  @spec classify_album_type(map()) :: String.t()
  def classify_album_type(%{secondary_types: types}) when is_list(types) do
    cond do
      "Soundtrack" in types -> "soundtrack"
      "Compilation" in types -> "compilation"
      "Mixtape/Street" in types -> "mix-tape"
      "DJ-mix" in types -> "mix-tape"
      true -> "artist"
    end
  end

  def classify_album_type(_), do: "artist"
end

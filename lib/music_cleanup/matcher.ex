defmodule MusicCleanup.Matcher do
  @moduledoc """
  Core identification module. Resolves fingerprinted files to MusicBrainz
  recordings and releases, ranks album memberships, and updates file metadata.
  """

  require Logger

  alias MusicCleanup.Db

  @query_fingerprinted """
  SELECT id, fingerprint, fingerprint_duration, raw_track_num, raw_disc_num, status FROM files
  WHERE status = 'fingerprinted'
  """

  # Refresh re-identifies matches made before confidence was tracked; a human
  # (`review:`) decision is never overwritten.
  @query_refresh """
  SELECT id, fingerprint, fingerprint_duration, raw_track_num, raw_disc_num, status FROM files
  WHERE (status = 'fingerprinted' OR (status = 'matched' AND confidence IS NULL))
    AND (review_notes IS NULL OR review_notes NOT LIKE 'review:%')
  """

  @default_threshold 0.7
  @max_candidates 10

  @delete_candidates "DELETE FROM file_candidates WHERE file_id = ? AND source = 'acoustid'"

  @insert_candidate """
  INSERT INTO file_candidates
    (file_id, source, mbid_recording, title, artist_credit, score, rank, created_at)
  VALUES (?1, 'acoustid', ?2, ?3, ?4, ?5, ?6, datetime('now'))
  """

  @select_first_candidate """
  UPDATE file_candidates SET selected = 1
  WHERE file_id = ? AND source = 'acoustid' AND rank = 1
  """

  @delete_memberships "DELETE FROM album_memberships WHERE file_id = ? AND source = 'musicbrainz'"

  @update_matched """
  UPDATE files
  SET clean_artist = ?1, clean_album_artist = ?2, clean_title = ?3,
      mbid_recording = ?4, mbid_release = ?5, mbid_release_group = ?6,
      us_release_date = ?7, status = 'matched', matched_at = datetime('now'),
      clean_album = ?8, clean_year = ?9, clean_date = ?10,
      clean_track_num = ?11, clean_disc_num = ?12, confidence = ?13,
      needs_review = ?14, review_notes = ?15
  WHERE id = ?16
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

  With `refresh: true`, an already matched file is only downgraded on a
  definitive AcoustID answer (no recordings); an AcoustID or MusicBrainz error,
  or a recording with no releases, leaves it as it was, logs a warning, and is
  not counted.
  """
  @spec identify(Exqlite.Sqlite3.db(), keyword()) :: {:ok, non_neg_integer()}
  def identify(db, opts \\ []) do
    threshold = Keyword.get(opts, :threshold, @default_threshold)
    query = if Keyword.get(opts, :refresh, false), do: @query_refresh, else: @query_fingerprinted

    acoustid = MusicCleanup.AcoustID.impl()
    musicbrainz = MusicCleanup.MusicBrainz.impl()
    wikidata = MusicCleanup.Wikidata.impl()

    {:ok, rows} = Db.query(db, query)

    count =
      Enum.reduce(rows, 0, fn [id, fingerprint, duration, track, disc, status], acc ->
        file = %{id: id, track: track, disc: disc, threshold: threshold, status: status}

        case identify_file(db, file, fingerprint, duration, acoustid, musicbrainz, wikidata) do
          :ok -> acc + 1
          :unidentifiable -> acc + 1
          :skipped -> acc
        end
      end)

    {:ok, count}
  end

  defp identify_file(db, file, fingerprint, duration, acoustid, musicbrainz, wikidata) do
    file_id = file.id
    lookup = acoustid.lookup(fingerprint, duration)

    with {:ok, results} when results != [] <- lookup,
         %{recordings: [first_recording | _]} = best <- best_acoustid_result(results),
         recording_mbid <- first_recording.mbid,
         {:ok, metadata} <- musicbrainz.recording_metadata(recording_mbid),
         {:ok, releases} when releases != [] <- musicbrainz.recording_releases(recording_mbid) do
      :ok = persist_candidates(db, file_id, results)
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
        original.release_group_title || original.release_title,
        extract_year(original.first_release_date),
        original.first_release_date,
        file.track,
        file.disc,
        best.score,
        if(best.score < file.threshold, do: 1, else: 0),
        if(best.score < file.threshold, do: "low_confidence"),
        file_id
      ])

      Db.execute(db, @select_first_candidate, [file_id])
      Db.execute(db, @delete_memberships, [file_id])
      create_album_memberships(db, file_id, ranked, metadata)
      :ok
    else
      failure -> fail(db, file, lookup, failure)
    end
  end

  # Only "AcoustID knows no recording" is definitive; anything else may be
  # transient, so an existing match is kept untouched.
  defp fail(db, %{status: "matched"} = file, lookup, failure) do
    if definitive?(lookup) do
      mark_unidentifiable(db, file.id, lookup)
    else
      Logger.warning("identify: kept match for file #{file.id}: #{inspect(failure)}")
      :skipped
    end
  end

  defp fail(db, file, lookup, _failure), do: mark_unidentifiable(db, file.id, lookup)

  defp definitive?({:ok, results}), do: best_acoustid_result(results) == nil
  defp definitive?(_), do: false

  defp mark_unidentifiable(db, file_id, lookup) do
    with {:ok, [_ | _] = results} <- lookup, do: persist_candidates(db, file_id, results)
    Db.execute(db, @update_unidentifiable, [file_id])
    :unidentifiable
  end

  @doc """
  Replace the file's AcoustID candidates with up to #{@max_candidates} ranked
  (result, recording) pairs, best score first. Nothing is marked selected here.
  """
  @spec persist_candidates(Exqlite.Sqlite3.db(), integer(), [map()]) :: :ok
  def persist_candidates(db, file_id, results) do
    Db.execute(db, @delete_candidates, [file_id])

    results
    |> Enum.sort_by(& &1.score, :desc)
    |> Enum.flat_map(fn r -> Enum.map(r.recordings, &{r, &1}) end)
    |> Enum.take(@max_candidates)
    |> Enum.with_index(1)
    |> Enum.each(fn {{r, rec}, rank} ->
      Db.execute(db, @insert_candidate, [
        file_id,
        rec.mbid,
        rec[:title],
        rec[:artist],
        r.score,
        rank
      ])
    end)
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

  @doc "Leading year of an ISO-ish date string (`\"1979-11-30\"` -> 1979), or nil."
  @spec extract_year(String.t() | nil) :: integer() | nil
  def extract_year(nil), do: nil

  def extract_year(date) when is_binary(date) do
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

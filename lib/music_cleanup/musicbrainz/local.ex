defmodule MusicCleanup.MusicBrainz.Local do
  @moduledoc """
  MusicBrainz client backed by a local PostgreSQL database dump.

  Queries the `musicbrainz` schema directly using Postgrex. Requires
  `pg_trgm` for fuzzy artist search — see `MusicCleanup.MusicBrainz.Local.Setup`
  to create the necessary indexes.
  """

  @behaviour MusicCleanup.MusicBrainz

  defp pool do
    Application.get_env(:music_cleanup, :musicbrainz_pool, MusicCleanup.MBPool)
  end

  # --- Callbacks ---

  @impl true
  def search_artist(name) do
    sql = """
    SELECT a.gid::text, a.name, a.comment,
      greatest(
        similarity(a.name, $1),
        coalesce(
          (SELECT max(similarity(aa.name, $1))
           FROM musicbrainz.artist_alias aa
           WHERE aa.artist = a.id), 0)
      ) AS score
    FROM musicbrainz.artist a
    WHERE a.name % $1
       OR EXISTS (
         SELECT 1 FROM musicbrainz.artist_alias aa
         WHERE aa.artist = a.id AND aa.name % $1
       )
    ORDER BY score DESC
    LIMIT 10
    """

    case Postgrex.query(pool(), sql, [name]) do
      {:ok, %{rows: rows}} ->
        results =
          Enum.map(rows, fn [gid, artist_name, disambiguation, score] ->
            %{
              mbid: gid,
              name: artist_name,
              disambiguation: disambiguation,
              score: round(score * 100)
            }
          end)

        {:ok, results}

      {:error, %Postgrex.Error{} = err} ->
        {:error, {:postgrex, Exception.message(err)}}
    end
  end

  @impl true
  def artist_discography(mbid_artist) do
    sql = """
    SELECT rg.gid::text, rg.name, rgpt.name,
      array_agg(DISTINCT rgst.name) FILTER (WHERE rgst.name IS NOT NULL),
      min(CASE WHEN rc.date_year IS NOT NULL THEN
        rc.date_year::text || '-' ||
        lpad(coalesce(rc.date_month, 1)::text, 2, '0') || '-' ||
        lpad(coalesce(rc.date_day, 1)::text, 2, '0')
      END)
    FROM musicbrainz.release_group rg
    JOIN musicbrainz.release_group_primary_type rgpt ON rgpt.id = rg.type
    JOIN musicbrainz.artist_credit_name acn ON acn.artist_credit = rg.artist_credit
    JOIN musicbrainz.artist a ON a.id = acn.artist
    LEFT JOIN musicbrainz.release rel ON rel.release_group = rg.id
    LEFT JOIN musicbrainz.release_country rc ON rc.release = rel.id
    LEFT JOIN musicbrainz.release_group_secondary_type_join rgstj
      ON rgstj.release_group = rg.id
    LEFT JOIN musicbrainz.release_group_secondary_type rgst
      ON rgst.id = rgstj.secondary_type
    WHERE a.gid = $1::uuid
    GROUP BY rg.id, rg.gid, rg.name, rgpt.name
    ORDER BY 5 ASC NULLS LAST
    """

    case Postgrex.query(pool(), sql, [mbid_artist]) do
      {:ok, %{rows: rows}} ->
        results =
          Enum.map(rows, fn [gid, title, primary_type, secondary_types, first_release_date] ->
            %{
              mbid_release_group: gid,
              title: title,
              primary_type: primary_type,
              secondary_types: secondary_types || [],
              first_release_date: first_release_date
            }
          end)

        {:ok, results}

      {:error, %Postgrex.Error{} = err} ->
        {:error, {:postgrex, Exception.message(err)}}
    end
  end

  @impl true
  def recording_releases(mbid_recording) do
    sql = """
    SELECT rel.gid::text, rel.name,
      rg.gid::text, rg.name,
      rgpt.name,
      array_agg(DISTINCT rgst.name) FILTER (WHERE rgst.name IS NOT NULL),
      min(CASE WHEN rc.date_year IS NOT NULL THEN
        rc.date_year::text || '-' ||
        lpad(coalesce(rc.date_month, 1)::text, 2, '0') || '-' ||
        lpad(coalesce(rc.date_day, 1)::text, 2, '0')
      END),
      (SELECT min(
        rc_us.date_year::text || '-' ||
        lpad(coalesce(rc_us.date_month, 1)::text, 2, '0') || '-' ||
        lpad(coalesce(rc_us.date_day, 1)::text, 2, '0'))
       FROM musicbrainz.release_country rc_us
       JOIN musicbrainz.area ar ON ar.id = rc_us.country
       JOIN musicbrainz.iso_3166_1 iso ON iso.area = ar.id
       WHERE rc_us.release = rel.id
         AND iso.code = 'US'
         AND rc_us.date_year IS NOT NULL)
    FROM musicbrainz.recording rec
    JOIN musicbrainz.track t ON t.recording = rec.id
    JOIN musicbrainz.medium m ON m.id = t.medium
    JOIN musicbrainz.release rel ON rel.id = m.release
    JOIN musicbrainz.release_group rg ON rg.id = rel.release_group
    LEFT JOIN musicbrainz.release_group_primary_type rgpt ON rgpt.id = rg.type
    LEFT JOIN musicbrainz.release_country rc ON rc.release = rel.id
    LEFT JOIN musicbrainz.release_group_secondary_type_join rgstj
      ON rgstj.release_group = rg.id
    LEFT JOIN musicbrainz.release_group_secondary_type rgst
      ON rgst.id = rgstj.secondary_type
    WHERE rec.gid = $1::uuid
    GROUP BY rel.id, rel.gid, rel.name, rg.gid, rg.name, rgpt.name
    ORDER BY 7 ASC NULLS LAST
    """

    case Postgrex.query(pool(), sql, [mbid_recording]) do
      {:ok, %{rows: rows}} ->
        results =
          Enum.map(rows, fn [
                              rel_gid,
                              rel_title,
                              rg_gid,
                              rg_title,
                              primary_type,
                              secondary_types,
                              first_release_date,
                              us_release_date
                            ] ->
            %{
              mbid_release: rel_gid,
              release_title: rel_title,
              mbid_release_group: rg_gid,
              release_group_title: rg_title,
              primary_type: primary_type,
              secondary_types: secondary_types || [],
              first_release_date: first_release_date,
              us_release_date: us_release_date
            }
          end)

        {:ok, results}

      {:error, %Postgrex.Error{} = err} ->
        {:error, {:postgrex, Exception.message(err)}}
    end
  end

  @impl true
  def recording_metadata(mbid_recording) do
    sql = """
    SELECT rec.name, ac.name, rec.length,
      (SELECT a.gid::text
       FROM musicbrainz.artist_credit_name acn
       JOIN musicbrainz.artist a ON a.id = acn.artist
       WHERE acn.artist_credit = rec.artist_credit
       ORDER BY acn.position
       LIMIT 1)
    FROM musicbrainz.recording rec
    JOIN musicbrainz.artist_credit ac ON ac.id = rec.artist_credit
    WHERE rec.gid = $1::uuid
    """

    case Postgrex.query(pool(), sql, [mbid_recording]) do
      {:ok, %{rows: [[title, artist_credit, duration_ms, mbid_artist]]}} ->
        {:ok,
         %{
           title: title,
           artist_credit: artist_credit,
           duration_ms: duration_ms,
           mbid_artist: mbid_artist
         }}

      {:ok, %{rows: []}} ->
        {:error, :not_found}

      {:error, %Postgrex.Error{} = err} ->
        {:error, {:postgrex, Exception.message(err)}}
    end
  end

  @impl true
  def search_recording(_query), do: {:error, :unsupported}

  @impl true
  def search_release(_query), do: {:error, :unsupported}

  @impl true
  def release_tracks(_mbid_release), do: {:error, :unsupported}
end

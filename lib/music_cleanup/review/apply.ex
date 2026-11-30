defmodule MusicCleanup.Review.Apply do
  @moduledoc """
  The one place a file's identity is rewritten from the review tool.

  `identity_ops/2` is pure: it turns a `Queries.next_review_file/2` map and an
  identity into `Store.label/1` ops, so the whole decision is one undoable batch.
  `from_candidate/3` resolves a recording MBID into an identity via MusicBrainz.
  """
  alias MusicCleanup.{Matcher, MusicBrainz, Wikidata}

  @type identity :: %{
          title: String.t() | nil,
          artist_credit: String.t() | nil,
          album_artist: String.t() | nil,
          album: String.t() | nil,
          track_num: integer() | nil,
          disc_num: integer() | nil,
          year: integer() | nil,
          date: String.t() | nil,
          us_release_date: String.t() | nil,
          mbid_recording: String.t() | nil,
          mbid_release: String.t() | nil,
          mbid_release_group: String.t() | nil,
          album_type: String.t() | nil,
          notes: String.t(),
          source: :candidate | :search | :manual | :group,
          candidate_id: integer() | nil
        }

  @doc """
  Ops, in order: the `files` update, one delete per existing membership, the
  new original membership, then candidate `selected` flags (`:candidate`) or a
  selected manual `file_candidates` row (`:manual`).
  """
  @spec identity_ops(map(), identity()) :: [tuple()]
  def identity_ops(file, identity) do
    now = DateTime.utc_now() |> DateTime.to_iso8601()

    files_op =
      {:update, "files", file.id,
       %{
         clean_title: identity.title,
         clean_artist: identity.artist_credit,
         clean_album_artist: identity.album_artist,
         clean_album: identity.album,
         clean_track_num: identity.track_num,
         clean_disc_num: identity.disc_num,
         clean_year: identity.year,
         clean_date: identity.date,
         mbid_recording: identity.mbid_recording,
         mbid_release: identity.mbid_release,
         mbid_release_group: identity.mbid_release_group,
         status: "matched",
         confidence: 1.0,
         needs_review: 0,
         review_notes: identity.notes,
         us_release_date: Map.get(identity, :us_release_date),
         matched_at: now
       }}

    deletes = for m <- file.memberships, do: {:delete, "album_memberships", m.id}

    membership =
      {:insert, "album_memberships",
       %{
         file_id: file.id,
         album_artist: identity.album_artist,
         album_name: identity.album,
         album_year: identity.year,
         album_type: Map.get(identity, :album_type) || "artist",
         is_original: 1,
         track_number: identity.track_num,
         disc_number: identity.disc_num || 1,
         mbid_release: identity.mbid_release,
         source: "review"
       }}

    [files_op | deletes] ++ [membership | candidate_ops(file, identity, now)]
  end

  defp candidate_ops(file, %{source: :candidate, candidate_id: cid}, _now) when cid != nil do
    others =
      for c <- file.candidates,
          c.selected == 1,
          c.id != cid,
          do: {:update, "file_candidates", c.id, %{selected: 0}}

    [{:update, "file_candidates", cid, %{selected: 1}} | others]
  end

  defp candidate_ops(file, %{source: :manual} = i, now) do
    [
      {:insert, "file_candidates",
       %{
         file_id: file.id,
         source: "manual",
         mbid_recording: i.mbid_recording,
         mbid_release: i.mbid_release,
         mbid_release_group: i.mbid_release_group,
         title: i.title,
         artist_credit: i.artist_credit,
         release_title: i.album,
         release_date: i.date,
         score: nil,
         rank: nil,
         selected: 1,
         created_at: now
       }}
    ]
  end

  defp candidate_ops(_file, _identity, _now), do: []

  @doc """
  Identity for `cand.mbid_recording` on its original release (head of
  `Matcher.rank_releases/1`), keeping the file's raw track/disc numbers.
  `opts` may override `:notes` (default `"review:candidate"`) and `:source`
  (default `:candidate`); `candidate_id` is `cand.id`.
  """
  @spec from_candidate(map(), map(), keyword()) :: {:ok, identity()} | {:error, term()}
  def from_candidate(cand, file, opts \\ []) do
    mb = MusicBrainz.impl()

    with {:ok, meta} <- mb.recording_metadata(cand.mbid_recording),
         {:ok, releases} <- mb.recording_releases(cand.mbid_recording),
         [original | _] <- Matcher.rank_releases(releases) do
      {:ok,
       %{
         title: meta.title,
         artist_credit: meta.artist_credit,
         album_artist: meta.artist_credit,
         album: original.release_group_title || original.release_title,
         track_num: file.raw.track_num,
         disc_num: file.raw.disc_num,
         year: Matcher.extract_year(original.first_release_date),
         date: original.first_release_date,
         us_release_date: nil,
         mbid_recording: cand.mbid_recording,
         mbid_release: original.mbid_release,
         mbid_release_group: original.mbid_release_group,
         album_type: Matcher.classify_album_type(original),
         notes: Keyword.get(opts, :notes, "review:candidate"),
         source: Keyword.get(opts, :source, :candidate),
         candidate_id: cand.id
       }
       |> resolve_us_date()}
    else
      [] -> {:error, :no_releases}
      {:error, _} = err -> err
    end
  end

  @doc """
  Set `identity.us_release_date` from Wikidata when it has a release group;
  any error (or no release group) leaves it nil.
  """
  @spec resolve_us_date(identity()) :: identity()
  def resolve_us_date(%{mbid_release_group: rg} = identity) when rg != nil do
    case Wikidata.impl().us_release_date(rg) do
      {:ok, date} -> Map.put(identity, :us_release_date, date)
      _ -> identity
    end
  end

  def resolve_us_date(identity), do: identity
end

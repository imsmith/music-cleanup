defmodule MusicCleanup.Review.ApplyTest do
  use ExUnit.Case, async: false
  alias MusicCleanup.Review.Apply

  setup do
    Application.put_env(:music_cleanup, :acoustid_impl, MusicCleanup.MockAcoustID)
    Application.put_env(:music_cleanup, :musicbrainz_impl, MusicCleanup.MockMusicBrainz)
    Application.put_env(:music_cleanup, :wikidata_impl, MusicCleanup.MockWikidata)

    on_exit(fn ->
      Application.delete_env(:music_cleanup, :acoustid_impl)
      Application.delete_env(:music_cleanup, :musicbrainz_impl)
      Application.delete_env(:music_cleanup, :wikidata_impl)
    end)
  end

  @file_map %{
    id: 7,
    raw: %{track_num: 6, disc_num: nil},
    memberships: [%{id: 11}, %{id: 12}],
    candidates: [
      %{id: 21, selected: 1},
      %{id: 22, selected: 0},
      %{id: 23, selected: 0}
    ]
  }

  @identity %{
    title: "Comfortably Numb",
    artist_credit: "Pink Floyd",
    album_artist: "Pink Floyd",
    album: "The Wall",
    track_num: 6,
    disc_num: nil,
    year: 1979,
    date: "1979-11-30",
    us_release_date: "1979-12-08",
    mbid_recording: "rec-comfortably-numb",
    mbid_release: "rel-the-wall",
    mbid_release_group: "rg-the-wall",
    notes: "review:candidate",
    source: :candidate,
    candidate_id: 22
  }

  test "identity_ops: files update, membership deletes, insert, candidate flags in order" do
    ops = Apply.identity_ops(@file_map, @identity)

    assert [
             {:update, "files", 7, f},
             {:delete, "album_memberships", 11},
             {:delete, "album_memberships", 12},
             {:insert, "album_memberships", m},
             {:update, "file_candidates", 22, %{selected: 1}},
             {:update, "file_candidates", 21, %{selected: 0}}
           ] = ops

    assert %{
             clean_title: "Comfortably Numb",
             clean_artist: "Pink Floyd",
             clean_album_artist: "Pink Floyd",
             clean_album: "The Wall",
             clean_track_num: 6,
             clean_disc_num: nil,
             clean_year: 1979,
             clean_date: "1979-11-30",
             mbid_recording: "rec-comfortably-numb",
             mbid_release: "rel-the-wall",
             mbid_release_group: "rg-the-wall",
             status: "matched",
             confidence: 1.0,
             needs_review: 0,
             review_notes: "review:candidate",
             us_release_date: "1979-12-08",
             matched_at: at
           } = f

    assert {:ok, _, 0} = DateTime.from_iso8601(at)

    assert m == %{
             file_id: 7,
             album_artist: "Pink Floyd",
             album_name: "The Wall",
             album_year: 1979,
             album_type: "artist",
             is_original: 1,
             track_number: 6,
             disc_number: 1,
             mbid_release: "rel-the-wall",
             source: "review"
           }
  end

  test "identity_ops: :search touches no candidates" do
    ops = Apply.identity_ops(@file_map, %{@identity | source: :search, candidate_id: nil})
    assert [{:update, "files", 7, _}, {:delete, _, 11}, {:delete, _, 12}, {:insert, _, _}] = ops
  end

  test "identity_ops: :manual appends a selected manual candidate" do
    identity = %{
      @identity
      | source: :manual,
        candidate_id: nil,
        notes: "review:manual",
        mbid_recording: nil,
        mbid_release: nil,
        mbid_release_group: nil
    }

    ops = Apply.identity_ops(%{@file_map | memberships: []}, identity)

    assert [
             {:update, "files", 7, _},
             {:insert, "album_memberships", _},
             {:insert, "file_candidates", c}
           ] = ops

    assert %{
             file_id: 7,
             source: "manual",
             title: "Comfortably Numb",
             artist_credit: "Pink Floyd",
             release_title: "The Wall",
             release_date: "1979-11-30",
             score: nil,
             rank: nil,
             selected: 1,
             created_at: _
           } = c
  end

  test "from_candidate builds identity from the original release" do
    assert {:ok, i} =
             Apply.from_candidate(%{mbid_recording: "rec-comfortably-numb", id: 22}, @file_map)

    assert %{
             title: "Comfortably Numb",
             artist_credit: "Pink Floyd",
             album_artist: "Pink Floyd",
             album: "The Wall",
             track_num: 6,
             disc_num: nil,
             year: 1979,
             date: "1979-11-30",
             mbid_recording: "rec-comfortably-numb",
             mbid_release: "rel-the-wall",
             mbid_release_group: "rg-the-wall",
             album_type: "artist",
             notes: "review:candidate",
             source: :candidate,
             candidate_id: 22
           } = i
  end

  test "from_candidate resolves the US release date via Wikidata" do
    assert {:ok, %{us_release_date: "1979-11-30"}} =
             Apply.from_candidate(%{mbid_recording: "rec-comfortably-numb", id: 22}, @file_map)
  end

  test "resolve_us_date leaves nil without a release group" do
    i = %{@identity | mbid_release_group: nil, us_release_date: nil}
    assert Apply.resolve_us_date(i) == i
  end

  test "from_candidate with search overrides" do
    assert {:ok, %{notes: "review:search", source: :search, candidate_id: nil}} =
             Apply.from_candidate(%{mbid_recording: "rec-comfortably-numb", id: nil}, @file_map,
               notes: "review:search",
               source: :search
             )
  end

  test "from_candidate passes through a metadata error" do
    assert {:error, :not_found} =
             Apply.from_candidate(%{mbid_recording: "rec-gone", id: nil}, @file_map)
  end

  test "identity_ops: membership album_type comes from the identity" do
    ops = Apply.identity_ops(@file_map, Map.put(@identity, :album_type, "compilation"))

    assert [{:insert, "album_memberships", %{album_type: "compilation"}}] =
             Enum.filter(ops, &match?({:insert, "album_memberships", _}, &1))
  end
end

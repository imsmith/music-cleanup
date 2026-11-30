defmodule MusicCleanup.MusicBrainz do
  @moduledoc """
  Behaviour for MusicBrainz API interactions.

  Implementations must provide artist search, discography lookup,
  recording release lookup, and recording metadata retrieval.
  """

  @doc "Search for artists by name. Returns a list of candidate maps."
  @callback search_artist(name :: String.t()) :: {:ok, [map()]} | {:error, term()}

  @doc "Fetch an artist's discography by MusicBrainz artist ID."
  @callback artist_discography(mbid_artist :: String.t()) :: {:ok, [map()]} | {:error, term()}

  @doc "Fetch releases associated with a recording by MusicBrainz recording ID."
  @callback recording_releases(mbid_recording :: String.t()) :: {:ok, [map()]} | {:error, term()}

  @doc "Fetch metadata for a recording by MusicBrainz recording ID."
  @callback recording_metadata(mbid_recording :: String.t()) :: {:ok, map()} | {:error, term()}

  @doc "Search recordings by free text. Each result carries the releases it appears on."
  @callback search_recording(query :: String.t()) :: {:ok, [map()]} | {:error, term()}

  @doc "Search releases by free text."
  @callback search_release(query :: String.t()) :: {:ok, [map()]} | {:error, term()}

  @doc "Fetch the flattened tracklist (all media) of a release by MusicBrainz release ID."
  @callback release_tracks(mbid_release :: String.t()) :: {:ok, [map()]} | {:error, term()}

  @doc "Return the configured implementation module."
  @spec impl() :: module()
  def impl,
    do: Application.get_env(:music_cleanup, :musicbrainz_impl, MusicCleanup.MusicBrainz.Remote)
end

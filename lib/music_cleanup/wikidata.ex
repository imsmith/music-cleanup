defmodule MusicCleanup.Wikidata do
  @moduledoc """
  Behaviour for Wikidata queries.

  Implementations look up US release dates for MusicBrainz release groups.
  """

  @doc "Look up the US release date for a release group by MusicBrainz release group ID."
  @callback us_release_date(mbid_release_group :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}

  @doc "Return the configured implementation module."
  @spec impl() :: module()
  def impl, do: Application.get_env(:music_cleanup, :wikidata_impl, MusicCleanup.Wikidata.Remote)
end

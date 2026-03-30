defmodule MusicCleanup.MusicBrainz.Remote do
  @moduledoc """
  Remote MusicBrainz API client.

  Implements the MusicBrainz behaviour via HTTP requests to the
  MusicBrainz web service. Parse functions are public for testability.
  """

  @behaviour MusicCleanup.MusicBrainz

  @base_url "https://musicbrainz.org/ws/2"
  @user_agent "MusicCleanup/0.1.0 (https://github.com/imsmith/music-metadata-cleanup)"

  @impl true
  def search_artist(name) do
    case get("/artist", query: [query: name, fmt: "json", limit: 10]) do
      {:ok, json} -> {:ok, parse_artist_search(json)}
      {:error, _} = err -> err
    end
  end

  @impl true
  def artist_discography(mbid_artist) do
    case get("/release-group",
           query: [artist: mbid_artist, type: "album", fmt: "json", limit: 100]
         ) do
      {:ok, json} -> {:ok, parse_discography(json)}
      {:error, _} = err -> err
    end
  end

  @impl true
  def recording_releases(mbid_recording) do
    case get("/recording/#{mbid_recording}",
           query: [inc: "releases+release-groups+artist-credits", fmt: "json"]
         ) do
      {:ok, json} -> {:ok, parse_recording_releases(json)}
      {:error, _} = err -> err
    end
  end

  @impl true
  def recording_metadata(mbid_recording) do
    case get("/recording/#{mbid_recording}", query: [inc: "artist-credits", fmt: "json"]) do
      {:ok, json} -> {:ok, parse_recording_metadata(json)}
      {:error, _} = err -> err
    end
  end

  # --- Parse functions (public for testing) ---

  @doc "Parse artist search results from MusicBrainz JSON."
  def parse_artist_search(%{"artists" => artists}) do
    Enum.map(artists, fn a ->
      %{
        mbid: a["id"],
        name: a["name"],
        disambiguation: a["disambiguation"],
        score: a["score"]
      }
    end)
  end

  def parse_artist_search(_), do: []

  @doc "Parse release-group (discography) results from MusicBrainz JSON."
  def parse_discography(%{"release-groups" => groups}) do
    Enum.map(groups, fn g ->
      %{
        mbid_release_group: g["id"],
        title: g["title"],
        primary_type: g["primary-type"],
        secondary_types: g["secondary-types"] || [],
        first_release_date: g["first-release-date"]
      }
    end)
  end

  def parse_discography(_), do: []

  @doc "Parse recording releases from MusicBrainz JSON."
  def parse_recording_releases(%{"releases" => releases}) do
    Enum.map(releases, fn r ->
      rg = r["release-group"] || %{}

      %{
        mbid_release: r["id"],
        release_title: r["title"],
        mbid_release_group: rg["id"],
        release_group_title: rg["title"],
        primary_type: rg["primary-type"],
        secondary_types: rg["secondary-types"] || [],
        first_release_date: r["date"],
        us_release_date: extract_us_date(r["release-events"])
      }
    end)
  end

  def parse_recording_releases(_), do: []

  @doc "Parse recording metadata from MusicBrainz JSON."
  def parse_recording_metadata(json) do
    credits = json["artist-credit"] || []

    artist_credit =
      credits
      |> Enum.map(fn c -> (c["name"] || "") <> (c["joinphrase"] || "") end)
      |> Enum.join()

    first_artist = List.first(credits) || %{}
    artist_map = first_artist["artist"] || %{}

    %{
      title: json["title"],
      artist_credit: artist_credit,
      duration_ms: json["length"],
      mbid_artist: artist_map["id"]
    }
  end

  # --- Private ---

  defp get(path, opts) do
    MusicCleanup.RateLimiter.acquire(:musicbrainz)

    case Req.get(@base_url <> path,
           headers: [{"user-agent", @user_agent}],
           params: Keyword.get(opts, :query, [])
         ) do
      {:ok, %{status: 200, body: body}} -> {:ok, body}
      {:ok, %{status: status}} -> {:error, {:http, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp extract_us_date(nil), do: nil
  defp extract_us_date([]), do: nil

  defp extract_us_date(events) do
    Enum.find_value(events, fn event ->
      codes = get_in(event, ["area", "iso-3166-1-codes"]) || []

      if "US" in codes do
        event["date"]
      end
    end)
  end
end

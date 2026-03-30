defmodule MusicCleanup.AcoustID.Remote do
  @moduledoc """
  Remote AcoustID API client.

  Implements the AcoustID behaviour via HTTP requests to the
  AcoustID lookup service. Parse functions are public for testability.
  """

  @behaviour MusicCleanup.AcoustID

  @base_url "https://api.acoustid.org/v2/lookup"

  @impl true
  def lookup(fingerprint, duration) do
    MusicCleanup.RateLimiter.acquire(:acoustid)

    api_key = Application.get_env(:music_cleanup, :acoustid_api_key, "")

    case Req.get(@base_url,
           params: [
             client: api_key,
             meta: "recordings",
             duration: duration,
             fingerprint: fingerprint
           ]
         ) do
      {:ok, %{status: 200, body: body}} -> {:ok, parse_lookup(body)}
      {:ok, %{status: status}} -> {:error, {:http, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Parse AcoustID lookup results from JSON response."
  def parse_lookup(%{"status" => "ok", "results" => results}) do
    Enum.map(results, fn result ->
      recordings =
        (result["recordings"] || [])
        |> Enum.map(fn rec ->
          artists = rec["artists"] || []
          first_artist = List.first(artists) || %{}

          %{
            mbid: rec["id"],
            title: rec["title"],
            artist: first_artist["name"]
          }
        end)

      %{
        acoustid: result["id"],
        score: result["score"],
        recordings: recordings
      }
    end)
  end

  def parse_lookup(_), do: []
end

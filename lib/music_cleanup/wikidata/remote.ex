defmodule MusicCleanup.Wikidata.Remote do
  @moduledoc """
  Remote Wikidata SPARQL client.

  Implements the Wikidata behaviour via HTTP requests to the
  Wikidata Query Service. Parse and query-building functions are
  public for testability.
  """

  @behaviour MusicCleanup.Wikidata

  @sparql_url "https://query.wikidata.org/sparql"

  @impl true
  def us_release_date(mbid_release_group) do
    MusicCleanup.RateLimiter.acquire(:wikidata)

    sparql = build_sparql(mbid_release_group)

    case Req.get(@sparql_url, params: [query: sparql, format: "json"]) do
      {:ok, %{status: 200, body: body}} -> {:ok, parse_sparql_result(body)}
      {:ok, %{status: status}} -> {:error, {:http, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Build a SPARQL query for US release date lookup by MusicBrainz release group ID."
  def build_sparql(mbid_release_group) do
    """
    SELECT ?usDate WHERE {
      ?item wdt:P436 "#{mbid_release_group}" .
      ?item p:P577 ?pubStatement .
      ?pubStatement ps:P577 ?usDate .
      ?pubStatement pq:P291 wd:Q30 .
    }
    LIMIT 1\
    """
  end

  @doc "Parse a SPARQL JSON result, extracting the US release date as a date string."
  def parse_sparql_result(%{"results" => %{"bindings" => [first | _]}}) do
    case get_in(first, ["usDate", "value"]) do
      nil -> nil
      value -> extract_date(value)
    end
  end

  def parse_sparql_result(_), do: nil

  defp extract_date(value) do
    date =
      case String.split(value, "T", parts: 2) do
        [date_part, _] -> date_part
        [date_part] -> date_part
      end

    if String.length(date) >= 10, do: date, else: nil
  end
end

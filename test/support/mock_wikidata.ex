defmodule MusicCleanup.MockWikidata do
  @moduledoc false
  @behaviour MusicCleanup.Wikidata

  @impl true
  def us_release_date("rg-the-wall"), do: {:ok, "1979-11-30"}
  def us_release_date(_), do: {:ok, nil}
end

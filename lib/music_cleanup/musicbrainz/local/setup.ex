defmodule MusicCleanup.MusicBrainz.Local.Setup do
  @moduledoc """
  Creates trigram indexes on the local MusicBrainz PostgreSQL database.

  Run `create_indexes/1` once after loading a MusicBrainz database dump
  to enable fuzzy search via `pg_trgm`.
  """

  require Logger

  @doc """
  Create `pg_trgm` extension and GIN trigram indexes for fuzzy search.

  Expects a Postgrex pool (pid or registered name) as the argument.
  """
  @spec create_indexes(GenServer.server()) :: :ok | {:error, term()}
  def create_indexes(pool) do
    statements = [
      {"pg_trgm extension", "CREATE EXTENSION IF NOT EXISTS pg_trgm"},
      {"artist.name trigram index",
       "CREATE INDEX IF NOT EXISTS artist_name_trgm ON musicbrainz.artist USING gin (name gin_trgm_ops)"},
      {"artist_alias.name trigram index",
       "CREATE INDEX IF NOT EXISTS artist_alias_name_trgm ON musicbrainz.artist_alias USING gin (name gin_trgm_ops)"},
      {"recording.name trigram index",
       "CREATE INDEX IF NOT EXISTS recording_name_trgm ON musicbrainz.recording USING gin (name gin_trgm_ops)"}
    ]

    Enum.reduce_while(statements, :ok, fn {label, sql}, :ok ->
      Logger.info("MusicBrainz Local Setup: creating #{label}")

      case Postgrex.query(pool, sql, []) do
        {:ok, _} ->
          {:cont, :ok}

        {:error, %Postgrex.Error{} = err} ->
          {:halt, {:error, {:postgrex, label, Exception.message(err)}}}
      end
    end)
  end
end

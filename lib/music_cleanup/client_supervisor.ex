defmodule MusicCleanup.ClientSupervisor do
  @moduledoc """
  Supervisor for rate limiter processes.
  Uses rest_for_one — if a rate limiter crashes, downstream limiters restart too.
  Only starts rate limiters for services configured as :remote.
  """
  use Supervisor

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(opts) do
    config = Keyword.get(opts, :config, %{})
    db_mode = get_in_config(config, [:databases, :mode], :remote)

    children =
      if db_mode == :remote do
        [
          Supervisor.child_spec(
            {MusicCleanup.RateLimiter, name: :acoustid, rate: 3, interval_ms: 1_000},
            id: :acoustid_rate_limiter
          ),
          Supervisor.child_spec(
            {MusicCleanup.RateLimiter, name: :musicbrainz, rate: 1, interval_ms: 1_000},
            id: :musicbrainz_rate_limiter
          ),
          Supervisor.child_spec(
            {MusicCleanup.RateLimiter, name: :wikidata, rate: 10, interval_ms: 1_000},
            id: :wikidata_rate_limiter
          )
        ]
      else
        [
          Supervisor.child_spec(
            {MusicCleanup.RateLimiter, name: :wikidata, rate: 10, interval_ms: 1_000},
            id: :wikidata_rate_limiter
          )
        ]
      end

    Supervisor.init(children, strategy: :rest_for_one)
  end

  defp get_in_config(config, keys, default) do
    Enum.reduce_while(keys, config, fn key, acc ->
      case acc do
        %{^key => val} -> {:cont, val}
        _ -> {:halt, default}
      end
    end)
  end
end

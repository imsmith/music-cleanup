defmodule MusicCleanup.Review.Search do
  @moduledoc """
  Async MusicBrainz lookups for the review screens. Runs under
  `Review.TaskSupervisor` and sends `{:search_result, kind, query, result}` to
  `pid`, where `result` is `{:ok, list} | {:error, reason}`.

  `async_nolink` also delivers `{ref, result}` and `:DOWN` to the caller; a
  LiveView must treat both as no-ops.
  """
  alias MusicCleanup.MusicBrainz

  @calls %{
    artist: :search_artist,
    recording: :search_recording,
    release: :search_release,
    tracks: :release_tracks
  }

  @spec start(:artist | :recording | :release | :tracks, String.t(), pid()) :: {:ok, Task.t()}
  def start(kind, query, pid) when is_map_key(@calls, kind) do
    fun = Map.fetch!(@calls, kind)
    impl = MusicBrainz.impl()

    task =
      Task.Supervisor.async_nolink(MusicCleanup.Review.TaskSupervisor, fn ->
        result =
          try do
            apply(impl, fun, [query])
          rescue
            e -> {:error, Exception.message(e)}
          end

        send(pid, {:search_result, kind, query, result})
        result
      end)

    {:ok, task}
  end
end

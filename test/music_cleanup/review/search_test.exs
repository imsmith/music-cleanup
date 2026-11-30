defmodule MusicCleanup.Review.SearchTest do
  use ExUnit.Case, async: false
  alias MusicCleanup.Review.Search

  setup do
    prev = Application.get_env(:music_cleanup, :musicbrainz_impl)
    Application.put_env(:music_cleanup, :musicbrainz_impl, MusicCleanup.MockMusicBrainz)

    on_exit(fn ->
      if prev,
        do: Application.put_env(:music_cleanup, :musicbrainz_impl, prev),
        else: Application.delete_env(:music_cleanup, :musicbrainz_impl)
    end)

    start_supervised!({Task.Supervisor, name: MusicCleanup.Review.TaskSupervisor})
    :ok
  end

  test "start/3 sends the search result to the caller" do
    assert {:ok, %Task{}} = Search.start(:artist, "Boston", self())
    assert_receive {:search_result, :artist, "Boston", {:ok, [_, _]}}
  end
end

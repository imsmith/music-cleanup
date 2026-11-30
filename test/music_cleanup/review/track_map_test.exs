defmodule MusicCleanup.Review.TrackMapTest do
  use ExUnit.Case, async: false
  alias MusicCleanup.Review.TrackMap

  defp file(id, raw, name, ms), do: %{id: id, raw_track_num: raw, filename: name, duration_ms: ms}

  @tracks for {n, ms} <- [{"1", 60_000}, {"2", 120_000}, {"3", 180_000}],
              do: %{number: n, position: n, title: "t#{n}", length_ms: ms}
  @t Map.new(@tracks, &{&1.number, &1})

  test "raw track number wins over filename and duration, across files" do
    files = [file(1, nil, "02 a.mp3", 180_000), file(2, 2, "01 b.mp3", 60_000)]
    assert TrackMap.map(files, @tracks) == %{1 => @t["3"], 2 => @t["2"]}
  end

  test "leading integer in the filename matches the parsed number" do
    assert TrackMap.map([file(1, nil, "03 - x.mp3", 0)], @tracks) == %{1 => @t["3"]}
  end

  test "duration within 3 s fills the rest, nearest first" do
    files = [file(1, 1, "a.mp3", 0), file(2, nil, "x.mp3", 182_500), file(3, nil, "y.mp3", 1)]
    assert TrackMap.map(files, @tracks) == %{1 => @t["1"], 2 => @t["3"], 3 => nil}
  end

  test "a track is never assigned twice by the automatic pass" do
    files = [file(1, 1, "01.mp3", 60_000), file(2, 1, "01.mp3", 60_000)]
    assert TrackMap.map(files, @tracks) == %{1 => @t["1"], 2 => nil}
    assert TrackMap.conflicts(TrackMap.map(files, @tracks)) == []
  end

  test "a non-numeric track number never matches by number" do
    tracks = [%{number: "A1", position: 1, title: "a", length_ms: 999_999}]
    assert TrackMap.map([file(1, 1, "1 x.mp3", 0)], tracks) == %{1 => nil}
  end

  test "conflicts/1 reports a doubly-assigned track" do
    assert TrackMap.conflicts(%{1 => @t["1"], 2 => @t["1"], 3 => @t["2"], 4 => nil}) == [@t["1"]]
  end

  test "raw_disc_num selects the disc; without one disc 1 wins" do
    d1 = %{number: "1", position: 1, disc: 1, title: "d1", length_ms: nil}
    d2 = %{number: "1", position: 1, disc: 2, title: "d2", length_ms: nil}
    on_two = Map.put(file(1, 1, "x.mp3", 0), :raw_disc_num, 2)
    plain = file(2, 1, "y.mp3", 0)
    assert TrackMap.map([on_two, plain], [d1, d2]) == %{1 => d2, 2 => d1}
    assert TrackMap.map([plain], [d2, d1]) == %{2 => d1}
  end
end

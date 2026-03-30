defmodule MusicCleanup.AcoustID.RemoteTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias MusicCleanup.AcoustID.Remote

  describe "parse_lookup/1" do
    test "parses results with recordings" do
      json = %{
        "status" => "ok",
        "results" => [
          %{
            "id" => "acoustid-1",
            "score" => 0.95,
            "recordings" => [
              %{
                "id" => "rec-mbid-1",
                "title" => "Comfortably Numb",
                "artists" => [%{"id" => "artist-1", "name" => "Pink Floyd"}]
              },
              %{
                "id" => "rec-mbid-2",
                "title" => "Comfortably Numb (live)",
                "artists" => [%{"id" => "artist-1", "name" => "Pink Floyd"}]
              }
            ]
          }
        ]
      }

      assert [result] = Remote.parse_lookup(json)
      assert result.acoustid == "acoustid-1"
      assert result.score == 0.95
      assert length(result.recordings) == 2
      assert hd(result.recordings).mbid == "rec-mbid-1"
      assert hd(result.recordings).title == "Comfortably Numb"
      assert hd(result.recordings).artist == "Pink Floyd"
    end

    test "returns empty list for empty results" do
      json = %{"status" => "ok", "results" => []}
      assert Remote.parse_lookup(json) == []
    end

    test "handles results without recordings key" do
      json = %{
        "status" => "ok",
        "results" => [
          %{"id" => "acoustid-1", "score" => 0.5}
        ]
      }

      assert [result] = Remote.parse_lookup(json)
      assert result.acoustid == "acoustid-1"
      assert result.recordings == []
    end

    test "returns empty list for non-ok response" do
      json = %{"status" => "error", "error" => %{"message" => "bad request"}}
      assert Remote.parse_lookup(json) == []
    end
  end
end

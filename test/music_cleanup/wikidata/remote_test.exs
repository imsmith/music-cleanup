defmodule MusicCleanup.Wikidata.RemoteTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias MusicCleanup.Wikidata.Remote

  describe "build_sparql/1" do
    test "constructs valid SPARQL with the given MBID" do
      sparql = Remote.build_sparql("some-rg-mbid")
      assert sparql =~ ~s(wdt:P436 "some-rg-mbid")
      assert sparql =~ "SELECT ?usDate"
      assert sparql =~ "pq:P291 wd:Q30"
      assert sparql =~ "LIMIT 1"
    end
  end

  describe "parse_sparql_result/1" do
    test "extracts date from datetime value" do
      json = %{
        "results" => %{
          "bindings" => [
            %{"usDate" => %{"type" => "literal", "value" => "1979-11-30T00:00:00Z"}}
          ]
        }
      }

      assert Remote.parse_sparql_result(json) == "1979-11-30"
    end

    test "returns nil for empty bindings" do
      json = %{"results" => %{"bindings" => []}}
      assert Remote.parse_sparql_result(json) == nil
    end

    test "handles date-only value without T suffix" do
      json = %{
        "results" => %{
          "bindings" => [
            %{"usDate" => %{"type" => "literal", "value" => "1979-11-30"}}
          ]
        }
      }

      assert Remote.parse_sparql_result(json) == "1979-11-30"
    end

    test "returns nil for short date values" do
      json = %{
        "results" => %{
          "bindings" => [
            %{"usDate" => %{"type" => "literal", "value" => "1979"}}
          ]
        }
      }

      assert Remote.parse_sparql_result(json) == nil
    end

    test "returns nil for missing results key" do
      assert Remote.parse_sparql_result(%{}) == nil
    end
  end
end

defmodule MusicCleanup.Review.RangeTest do
  use ExUnit.Case, async: false
  alias MusicCleanup.Review.Range

  test "parses ranges" do
    assert Range.parse("bytes=0-99", 1000) == {:ok, 0, 100}
    assert Range.parse("bytes=900-", 1000) == {:ok, 900, 100}
    assert Range.parse("bytes=-100", 1000) == {:ok, 900, 100}
    assert Range.parse("bytes=990-5000", 1000) == {:ok, 990, 10}
  end

  test "oversized suffix returns whole file" do
    assert Range.parse("bytes=-5000", 1000) == {:ok, 0, 1000}
  end

  test "unsatisfiable" do
    assert Range.parse("bytes=2000-", 1000) == :unsatisfiable
    assert Range.parse("bytes=1000-1001", 1000) == :unsatisfiable
  end

  test "all for absent, malformed, or multiple ranges" do
    assert Range.parse(nil, 1000) == :all

    for h <- ["items=0-1", "bytes=a-b", "bytes=5-1", "bytes=0-1,5-6", "bytes=", "bytes=-"] do
      assert Range.parse(h, 1000) == :all, h
    end
  end
end

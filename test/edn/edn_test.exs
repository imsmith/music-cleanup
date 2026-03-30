defmodule EdnTest do
  use ExUnit.Case, async: true

  describe "decode/1" do
    test "decodes a simple map" do
      assert Edn.decode(~s({:name "Pink Floyd" :year 1965})) ==
               {:ok, %{name: "Pink Floyd", year: 1965}}
    end

    test "decodes nested structures" do
      assert Edn.decode(~s({:paths {:root "/mnt"} :tags [:flac :mp3]})) ==
               {:ok, %{paths: %{root: "/mnt"}, tags: [:flac, :mp3]}}
    end

    test "decodes with comments" do
      input = ";; config\n{:key \"value\" ; inline\n :num 42}"
      assert Edn.decode(input) == {:ok, %{key: "value", num: 42}}
    end

    test "decodes with discard" do
      assert Edn.decode("{:a 1 #_ :b #_ 2 :c 3}") == {:ok, %{a: 1, c: 3}}
    end

    test "decodes a set" do
      assert Edn.decode("\#{1 2 3}") == {:ok, MapSet.new([1, 2, 3])}
    end

    test "decodes tagged literal" do
      assert Edn.decode(~s(#inst "2024-01-01")) == {:ok, {:tagged, "inst", "2024-01-01"}}
    end

    test "returns error for invalid input" do
      assert {:error, _} = Edn.decode("{:a}")
    end
  end

  describe "decode_file/1" do
    @tag :tmp_dir
    test "reads and decodes an EDN file", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "test.edn")
      File.write!(path, ~s({:key "value"}))
      assert Edn.decode_file(path) == {:ok, %{key: "value"}}
    end

    test "returns error for missing file" do
      assert {:error, _} = Edn.decode_file("/nonexistent/path.edn")
    end
  end
end

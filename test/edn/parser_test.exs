defmodule Edn.ParserTest do
  use ExUnit.Case, async: true

  alias Edn.Parser

  # --- Primitives ---

  test "parses nil" do
    assert Parser.parse([:nil]) == {:ok, nil}
  end

  test "parses true" do
    assert Parser.parse([:true]) == {:ok, true}
  end

  test "parses false" do
    assert Parser.parse([:false]) == {:ok, false}
  end

  test "parses string" do
    assert Parser.parse([{:string, "hello"}]) == {:ok, "hello"}
  end

  test "parses integer" do
    assert Parser.parse([{:integer, 42}]) == {:ok, 42}
  end

  test "parses float" do
    assert Parser.parse([{:float, 3.14}]) == {:ok, 3.14}
  end

  test "parses keyword" do
    assert Parser.parse([{:keyword, :foo}]) == {:ok, :foo}
  end

  test "parses symbol" do
    assert Parser.parse([{:symbol, "bar"}]) == {:ok, {:symbol, "bar"}}
  end

  test "parses character" do
    assert Parser.parse([{:char, "a"}]) == {:ok, "a"}
  end

  # --- Collections ---

  test "parses empty map" do
    assert Parser.parse([:open_map, :close_map]) == {:ok, %{}}
  end

  test "parses map with entries" do
    tokens = [:open_map, {:keyword, :a}, {:integer, 1}, {:keyword, :b}, {:integer, 2}, :close_map]
    assert Parser.parse(tokens) == {:ok, %{a: 1, b: 2}}
  end

  test "parses empty vector" do
    assert Parser.parse([:open_vector, :close_vector]) == {:ok, []}
  end

  test "parses vector with elements" do
    tokens = [:open_vector, {:integer, 1}, {:integer, 2}, {:integer, 3}, :close_vector]
    assert Parser.parse(tokens) == {:ok, [1, 2, 3]}
  end

  test "parses empty list" do
    assert Parser.parse([:open_list, :close_list]) == {:ok, {:list, []}}
  end

  test "parses list with elements" do
    tokens = [:open_list, {:integer, 1}, {:integer, 2}, :close_list]
    assert Parser.parse(tokens) == {:ok, {:list, [1, 2]}}
  end

  test "parses empty set" do
    assert Parser.parse([:open_set, :close_map]) == {:ok, MapSet.new()}
  end

  test "parses set with elements" do
    tokens = [:open_set, {:integer, 1}, {:integer, 2}, {:integer, 3}, :close_map]
    assert Parser.parse(tokens) == {:ok, MapSet.new([1, 2, 3])}
  end

  # --- Nested ---

  test "parses nested maps" do
    tokens = [
      :open_map,
      {:keyword, :a},
      :open_map,
      {:keyword, :b},
      {:integer, 1},
      :close_map,
      :close_map
    ]

    assert Parser.parse(tokens) == {:ok, %{a: %{b: 1}}}
  end

  test "parses map with vector value" do
    tokens = [
      :open_map,
      {:keyword, :items},
      :open_vector,
      {:integer, 1},
      {:integer, 2},
      :close_vector,
      :close_map
    ]

    assert Parser.parse(tokens) == {:ok, %{items: [1, 2]}}
  end

  # --- Tagged literals ---

  test "parses tagged literal" do
    tokens = [{:tag, "inst"}, {:string, "2024-01-01"}]
    assert Parser.parse(tokens) == {:ok, {:tagged, "inst", "2024-01-01"}}
  end

  # --- Discard ---

  test "discard skips form and returns next" do
    tokens = [:discard, {:integer, 42}, {:integer, 7}]
    assert Parser.parse(tokens) == {:ok, 7}
  end

  test "discard inside vector" do
    tokens = [:open_vector, {:integer, 1}, :discard, {:integer, 2}, {:integer, 3}, :close_vector]
    assert Parser.parse(tokens) == {:ok, [1, 3]}
  end

  # --- Errors ---

  test "error on odd number of map elements" do
    tokens = [:open_map, {:keyword, :a}, {:integer, 1}, {:keyword, :b}, :close_map]
    assert {:error, _} = Parser.parse(tokens)
  end

  test "error on unclosed map" do
    tokens = [:open_map, {:keyword, :a}, {:integer, 1}]
    assert {:error, _} = Parser.parse(tokens)
  end

  test "error on empty input" do
    assert {:error, _} = Parser.parse([])
  end
end

defmodule Edn.LexerTest do
  @moduledoc "Tests for the EDN lexer tokenizer."
  use ExUnit.Case, async: true

  alias Edn.Lexer

  describe "atoms" do
    test "nil" do
      assert Lexer.tokenize("nil") == {:ok, [:nil]}
    end

    test "true" do
      assert Lexer.tokenize("true") == {:ok, [:true]}
    end

    test "false" do
      assert Lexer.tokenize("false") == {:ok, [:false]}
    end
  end

  describe "strings" do
    test "simple string" do
      assert Lexer.tokenize(~s("hello")) == {:ok, [{:string, "hello"}]}
    end

    test "empty string" do
      assert Lexer.tokenize(~s("")) == {:ok, [{:string, ""}]}
    end

    test "string with escape sequences" do
      assert Lexer.tokenize(~s("hello\\nworld")) == {:ok, [{:string, "hello\nworld"}]}
      assert Lexer.tokenize(~s("tab\\there")) == {:ok, [{:string, "tab\there"}]}
      assert Lexer.tokenize(~s("cr\\rhere")) == {:ok, [{:string, "cr\rhere"}]}
      assert Lexer.tokenize(~s("back\\\\slash")) == {:ok, [{:string, "back\\slash"}]}
      assert Lexer.tokenize(~s("has\\"quote")) == {:ok, [{:string, "has\"quote"}]}
    end

    test "string with unicode escape" do
      assert Lexer.tokenize(~s("\\u0041")) == {:ok, [{:string, "A"}]}
    end

    test "unterminated string" do
      assert {:error, _} = Lexer.tokenize(~s("unterminated))
    end

    test "invalid escape sequence" do
      assert {:error, _} = Lexer.tokenize(~s("bad\\x"))
    end
  end

  describe "numbers" do
    test "integer" do
      assert Lexer.tokenize("42") == {:ok, [{:integer, 42}]}
    end

    test "negative integer" do
      assert Lexer.tokenize("-7") == {:ok, [{:integer, -7}]}
    end

    test "zero" do
      assert Lexer.tokenize("0") == {:ok, [{:integer, 0}]}
    end

    test "float" do
      assert Lexer.tokenize("3.14") == {:ok, [{:float, 3.14}]}
    end

    test "negative float" do
      assert Lexer.tokenize("-2.5") == {:ok, [{:float, -2.5}]}
    end

    test "float with exponent" do
      assert Lexer.tokenize("1.5e10") == {:ok, [{:float, 1.5e10}]}
      assert Lexer.tokenize("1.5E10") == {:ok, [{:float, 1.5e10}]}
      assert Lexer.tokenize("1.5e+10") == {:ok, [{:float, 1.5e10}]}
      assert Lexer.tokenize("1.5e-3") == {:ok, [{:float, 1.5e-3}]}
    end

    test "float with M suffix (BigDecimal)" do
      assert Lexer.tokenize("3.14M") == {:ok, [{:float, 3.14}]}
    end

    test "integer with N suffix (BigInteger)" do
      assert Lexer.tokenize("42N") == {:ok, [{:integer, 42}]}
    end
  end

  describe "keywords" do
    test "simple keyword" do
      assert Lexer.tokenize(":foo") == {:ok, [{:keyword, :foo}]}
    end

    test "namespaced keyword" do
      assert Lexer.tokenize(":foo/bar") == {:ok, [{:keyword, :"foo/bar"}]}
    end

    test "hyphenated keyword" do
      assert Lexer.tokenize(":album-artist") == {:ok, [{:keyword, :"album-artist"}]}
    end
  end

  describe "symbols" do
    test "simple symbol" do
      assert Lexer.tokenize("foo") == {:ok, [{:symbol, "foo"}]}
    end

    test "namespaced symbol" do
      assert Lexer.tokenize("foo/bar") == {:ok, [{:symbol, "foo/bar"}]}
    end
  end

  describe "characters" do
    test "simple character" do
      assert Lexer.tokenize("\\c") == {:ok, [{:char, "c"}]}
    end

    test "newline character" do
      assert Lexer.tokenize("\\newline") == {:ok, [{:char, "\n"}]}
    end

    test "tab character" do
      assert Lexer.tokenize("\\tab") == {:ok, [{:char, "\t"}]}
    end

    test "space character" do
      assert Lexer.tokenize("\\space") == {:ok, [{:char, " "}]}
    end

    test "return character" do
      assert Lexer.tokenize("\\return") == {:ok, [{:char, "\r"}]}
    end
  end

  describe "delimiters" do
    test "curly braces (map)" do
      assert Lexer.tokenize("{}") == {:ok, [:open_map, :close_map]}
    end

    test "square brackets (vector)" do
      assert Lexer.tokenize("[]") == {:ok, [:open_vector, :close_vector]}
    end

    test "parentheses (list)" do
      assert Lexer.tokenize("()") == {:ok, [:open_list, :close_list]}
    end

    test "set literal" do
      assert Lexer.tokenize(~S(#{})) == {:ok, [:open_set, :close_map]}
    end
  end

  describe "tagged literals and discard" do
    test "tagged literal" do
      assert Lexer.tokenize("#inst") == {:ok, [{:tag, "inst"}]}
    end

    test "tagged literal with value" do
      {:ok, tokens} = Lexer.tokenize(~s(#inst "2024-01-01"))
      assert tokens == [{:tag, "inst"}, {:string, "2024-01-01"}]
    end

    test "discard" do
      {:ok, tokens} = Lexer.tokenize("#_ 42")
      assert tokens == [:discard, {:integer, 42}]
    end
  end

  describe "whitespace and comments" do
    test "spaces between tokens" do
      assert Lexer.tokenize("1 2 3") == {:ok, [{:integer, 1}, {:integer, 2}, {:integer, 3}]}
    end

    test "commas as whitespace" do
      assert Lexer.tokenize("1, 2, 3") == {:ok, [{:integer, 1}, {:integer, 2}, {:integer, 3}]}
    end

    test "line comments" do
      assert Lexer.tokenize("; this is a comment\n42") == {:ok, [{:integer, 42}]}
    end

    test "empty input" do
      assert Lexer.tokenize("") == {:ok, []}
    end

    test "whitespace only" do
      assert Lexer.tokenize("   \n\t  ") == {:ok, []}
    end
  end

  describe "complex expressions" do
    test "map with keywords and strings" do
      input = ~s({:title "Abbey Road", :artist "The Beatles"})

      {:ok, tokens} = Lexer.tokenize(input)

      assert tokens == [
               :open_map,
               {:keyword, :title},
               {:string, "Abbey Road"},
               {:keyword, :artist},
               {:string, "The Beatles"},
               :close_map
             ]
    end

    test "nested structures" do
      input = ~s({:tracks [1 2 3]})

      {:ok, tokens} = Lexer.tokenize(input)

      assert tokens == [
               :open_map,
               {:keyword, :tracks},
               :open_vector,
               {:integer, 1},
               {:integer, 2},
               {:integer, 3},
               :close_vector,
               :close_map
             ]
    end

    test "set with mixed types" do
      input = ~S(#{:a 1 "hello"})

      {:ok, tokens} = Lexer.tokenize(input)

      assert tokens == [
               :open_set,
               {:keyword, :a},
               {:integer, 1},
               {:string, "hello"},
               :close_map
             ]
    end
  end
end

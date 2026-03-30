defmodule SlugTest do
  @moduledoc "Tests for Slug.slugify/1"
  use ExUnit.Case, async: true

  describe "slugify/1" do
    test "lowercases" do
      assert Slug.slugify("Pink Floyd") == "pink-floyd"
    end

    test "replaces spaces with hyphens" do
      assert Slug.slugify("Another Brick in the Wall") == "another-brick-in-the-wall"
    end

    test "strips punctuation" do
      assert Slug.slugify("In the Flesh?") == "in-the-flesh"
    end

    test "collapses multiple hyphens" do
      assert Slug.slugify("Rock & Roll") == "rock-roll"
    end

    test "strips leading and trailing hyphens" do
      assert Slug.slugify("--hello--") == "hello"
    end

    test "transliterates accented characters" do
      assert Slug.slugify("Björk") == "bjork"
    end

    test "transliterates umlauts" do
      assert Slug.slugify("Mötley Crüe") == "motley-crue"
    end

    test "transliterates n-tilde" do
      assert Slug.slugify("Señorita") == "senorita"
    end

    test "handles commas" do
      assert Slug.slugify("Another Brick in the Wall, Pt. 1") == "another-brick-in-the-wall-pt-1"
    end

    test "handles apostrophes" do
      assert Slug.slugify("Don't Stop Me Now") == "dont-stop-me-now"
    end

    test "handles empty string" do
      assert Slug.slugify("") == ""
    end

    test "handles all-punctuation" do
      assert Slug.slugify("???!!!") == ""
    end

    test "preserves numbers" do
      assert Slug.slugify("Track 03") == "track-03"
    end

    test "handles parentheses" do
      assert Slug.slugify("Comfortably Numb (Live at Pompeii)") ==
               "comfortably-numb-live-at-pompeii"
    end

    test "handles curly braces for editions" do
      assert Slug.slugify("Dark Side of the Moon (1973) {edition-2011 Remaster}") ==
               "dark-side-of-the-moon-1973-{edition-2011-remaster}"
    end
  end
end

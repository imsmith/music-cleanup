defmodule MusicCleanup.FingerprintTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias MusicCleanup.Fingerprint

  describe "popcount/1" do
    test "zero" do
      assert Fingerprint.popcount(0) == 0
    end

    test "0xFFFFFFFF returns 32" do
      assert Fingerprint.popcount(0xFFFFFFFF) == 32
    end

    test "1 returns 1" do
      assert Fingerprint.popcount(1) == 1
    end

    test "0b10101010 returns 4" do
      assert Fingerprint.popcount(0b10101010) == 4
    end
  end

  describe "similarity/2" do
    test "identical fingerprints return 1.0" do
      fp = [123_456, 789_012, 345_678]
      assert Fingerprint.similarity(fp, fp) == 1.0
    end

    test "completely different fingerprints return 0.0" do
      fp_a = [0x00000000, 0x00000000, 0x00000000]
      fp_b = [0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF]
      assert Fingerprint.similarity(fp_a, fp_b) == 0.0
    end

    test "1-bit-different returns > 0.95" do
      fp_a = [0x00000000, 0x00000000, 0x00000000]
      fp_b = [0x00000001, 0x00000000, 0x00000000]
      assert Fingerprint.similarity(fp_a, fp_b) > 0.95
    end

    test "different length uses shorter" do
      fp_a = [0, 0, 0]
      fp_b = [0, 0]
      assert Fingerprint.similarity(fp_a, fp_b) == 1.0
    end

    test "empty first returns 0.0" do
      assert Fingerprint.similarity([], [1, 2, 3]) == 0.0
    end

    test "empty second returns 0.0" do
      assert Fingerprint.similarity([1, 2, 3], []) == 0.0
    end
  end
end

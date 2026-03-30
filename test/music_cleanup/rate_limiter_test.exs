defmodule MusicCleanup.RateLimiterTest do
  @moduledoc false
  use ExUnit.Case, async: false

  alias MusicCleanup.RateLimiter

  describe "allows requests within rate limit" do
    test "acquires multiple tokens when bucket is full" do
      pid = start_supervised!({RateLimiter, name: :rl_fast, rate: 100, interval_ms: 1_000})

      for _ <- 1..10 do
        assert :ok = RateLimiter.acquire(pid)
      end
    end
  end

  describe "blocks when bucket empty" do
    test "waits for refill before returning" do
      pid = start_supervised!({RateLimiter, name: :rl_slow, rate: 1, interval_ms: 1_000})

      # Drain the single token
      assert :ok = RateLimiter.acquire(pid)

      start = System.monotonic_time(:millisecond)
      assert :ok = RateLimiter.acquire(pid)
      elapsed = System.monotonic_time(:millisecond) - start

      assert elapsed >= 800, "Expected >= 800ms wait, got #{elapsed}ms"
    end
  end

  describe "refills tokens over time" do
    test "tokens become available after interval" do
      pid = start_supervised!({RateLimiter, name: :rl_refill, rate: 2, interval_ms: 500})

      # Drain both tokens
      assert :ok = RateLimiter.acquire(pid)
      assert :ok = RateLimiter.acquire(pid)

      # Wait for refill
      Process.sleep(600)

      start = System.monotonic_time(:millisecond)
      assert :ok = RateLimiter.acquire(pid)
      elapsed = System.monotonic_time(:millisecond) - start

      assert elapsed < 100, "Expected fast acquire after refill, got #{elapsed}ms"
    end
  end
end

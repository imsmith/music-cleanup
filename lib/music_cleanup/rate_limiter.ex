defmodule MusicCleanup.RateLimiter do
  @moduledoc """
  Token bucket rate limiter as a GenServer.

  Starts with `rate` tokens. Callers block via `acquire/1` until a token is
  available. Tokens refill at `rate` per `interval_ms`.
  """

  use GenServer

  @doc "Start the rate limiter. Options: `:name`, `:rate`, `:interval_ms`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    name = Keyword.get(opts, :name)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "Acquire a token, blocking until one is available."
  @spec acquire(GenServer.server()) :: :ok
  def acquire(server) do
    GenServer.call(server, :acquire, :infinity)
  end

  # --- Server ---

  @impl true
  def init(opts) do
    rate = Keyword.fetch!(opts, :rate)
    interval_ms = Keyword.fetch!(opts, :interval_ms)

    schedule_refill(interval_ms)

    {:ok,
     %{
       tokens: rate,
       rate: rate,
       interval_ms: interval_ms,
       waiting: :queue.new()
     }}
  end

  @impl true
  def handle_call(:acquire, _from, %{tokens: tokens} = state) when tokens > 0 do
    {:reply, :ok, %{state | tokens: tokens - 1}}
  end

  def handle_call(:acquire, from, state) do
    waiting = :queue.in(from, state.waiting)
    {:noreply, %{state | waiting: waiting}}
  end

  @impl true
  def handle_info(:refill, state) do
    schedule_refill(state.interval_ms)
    state = dispatch_waiting(%{state | tokens: state.rate})
    {:noreply, state}
  end

  defp dispatch_waiting(%{tokens: 0} = state), do: state

  defp dispatch_waiting(%{waiting: waiting, tokens: tokens} = state) do
    case :queue.out(waiting) do
      {:empty, _} ->
        state

      {{:value, from}, rest} ->
        GenServer.reply(from, :ok)
        dispatch_waiting(%{state | tokens: tokens - 1, waiting: rest})
    end
  end

  defp schedule_refill(interval_ms) do
    Process.send_after(self(), :refill, interval_ms)
  end
end

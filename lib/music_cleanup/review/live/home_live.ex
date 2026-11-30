defmodule MusicCleanup.Review.HomeLive do
  @moduledoc "Landing page: queue counts, what to run next, recent decisions with undo."
  use Phoenix.LiveView

  alias MusicCleanup.Db
  alias MusicCleanup.Review.Store
  alias MusicCleanup.Review.Live.Keys

  @queues [groups: "Groups", files: "Files", artists: "Artists", duplicates: "Duplicates"]
  @nav %{"1" => "/groups", "2" => "/files", "3" => "/artists", "4" => "/duplicates"}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(MusicCleanup.Review.PubSub, "review")
    {:ok, load(socket, Store.counts())}
  end

  @impl true
  def handle_info({:review_changed, counts}, socket), do: {:noreply, load(socket, counts)}

  @impl true
  def handle_event("undo", _params, socket), do: {:noreply, undo(socket)}
  def handle_event("key", %{"key" => "z"}, socket), do: {:noreply, undo(socket)}

  def handle_event("key", %{"key" => k}, socket) when is_map_key(@nav, k),
    do: {:noreply, push_navigate(socket, to: @nav[k])}

  def handle_event("key", _, socket), do: {:noreply, socket}

  defp undo(socket) do
    case Store.undo_last() do
      {:ok, _batch} -> socket
      {:error, reason} -> put_flash(socket, :error, Keys.undo_error(reason))
    end
  end

  defp load(socket, counts) do
    {:ok, [[unrefreshed]]} =
      Store.read(
        &Db.query(
          &1,
          "SELECT COUNT(*) FROM files WHERE status = 'matched' AND confidence IS NULL",
          []
        )
      )

    assign(socket,
      counts: counts,
      queues: @queues,
      unrefreshed: unrefreshed,
      batches: Store.recent_batches()
    )
  end

  defp zero?({remaining, _}), do: remaining == 0

  defp tag_ready?(c), do: zero?(c.groups) and zero?(c.files) and zero?(c.artists)

  @impl true
  def render(assigns) do
    ~H"""
    <div id="home" phx-hook="Keys">
      <h1>Review</h1>
      <p :if={msg = Phoenix.Flash.get(@flash, :error)} class="error">{msg}</p>
      <table>
        <tr :for={{key, label} <- @queues}>
          <% {remaining, total} = Map.fetch!(@counts, key) %>
          <td><a href={"/#{key}"}>{label}</a></td>
          <td>{remaining} / {total}</td>
          <td><progress max={total} value={total - remaining}></progress></td>
          <td>{if remaining == 0, do: "✓"}</td>
        </tr>
      </table>
      <section id="next">
        <%= if tag_ready?(@counts) do %>
          <p>mix music.tag can run now</p>
          <p>{@counts.skipped_by_dedup} files will be skipped until their duplicate group is confirmed</p>
          <p :if={zero?(@counts.duplicates)}>mix music.organize (Phase F) is next</p>
        <% else %>
          <p>Clear Groups, Files and Artists before running mix music.tag</p>
        <% end %>
      </section>
      <p :if={@unrefreshed > 0} id="refresh-note">
        {@unrefreshed} files identified before confidence tracking; run mix music.identify --refresh
      </p>
      <section id="batches">
        <div :for={b <- @batches} class="batch">
          {b.at} · {b.notes} · file #{b.file_id}
          <button phx-click="undo" phx-value-batch={b.batch_id} disabled={!b.undoable?}>
            Revert
          </button>
        </div>
      </section>
    </div>
    """
  end
end

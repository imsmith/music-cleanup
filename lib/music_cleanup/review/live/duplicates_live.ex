defmodule MusicCleanup.Review.DuplicatesLive do
  @moduledoc """
  Duplicate-group queue: confirm the pipeline's pick (`a`), choose another file
  (`1`-`9`), skip (`n`), undo (`z`), home (`Esc`).
  """
  use Phoenix.LiveView

  alias MusicCleanup.Deduplicator
  alias MusicCleanup.Review.{Queries, Store}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(MusicCleanup.Review.PubSub, "review")

    {:ok,
     socket
     |> assign(group: nil, last_id: nil, counts: {0, 0})
     |> load_group(nil)}
  end

  @impl true
  def handle_info({:review_changed, _counts}, socket), do: {:noreply, assign_counts(socket)}

  @impl true
  def handle_event("key", %{"key" => "Escape"}, socket),
    do: {:noreply, push_navigate(socket, to: "/")}

  def handle_event("key", %{"key" => "n"}, %{assigns: %{group: g}} = socket) when g != nil,
    do: {:noreply, load_group(socket, g.id)}

  def handle_event("key", %{"key" => "z"}, socket) do
    case Store.undo_last() do
      {:ok, _} -> {:noreply, reload_after_undo(socket)}
      {:error, reason} -> {:noreply, put_flash(socket, :error, "Cannot undo: #{inspect(reason)}")}
    end
  end

  def handle_event("key", %{"key" => "a"}, %{assigns: %{group: g}} = socket) when g != nil,
    do: {:noreply, apply_ops(socket, [confirm_op(g)])}

  def handle_event("key", %{"key" => k}, %{assigns: %{group: g}} = socket)
      when g != nil and k in ~w(1 2 3 4 5 6 7 8 9) do
    case Enum.at(g.files, String.to_integer(k) - 1) do
      nil -> {:noreply, socket}
      %{id: id} when id == g.primary_file_id -> {:noreply, apply_ops(socket, [confirm_op(g)])}
      file -> {:noreply, choose(socket, g, file.id)}
    end
  end

  def handle_event("key", _, socket), do: {:noreply, socket}

  defp confirm_op(g), do: {:update, "duplicate_groups", g.id, %{resolved: 1}}

  defp choose(socket, g, new_id) do
    others = for f <- g.files, f.id != new_id, do: f.id

    case Store.read(&{:ok, Deduplicator.memberships_to_merge(&1, new_id, others)}) do
      {:ok, rows} ->
        apply_ops(socket, [
          {:update, "files", g.primary_file_id, %{is_primary: 0}},
          {:update, "files", new_id, %{is_primary: 1}},
          {:update, "duplicate_groups", g.id, %{primary_file_id: new_id, resolved: 1}}
          | Enum.map(rows, &{:insert, "album_memberships", &1})
        ])

      {:error, reason} ->
        put_flash(socket, :error, inspect(reason))
    end
  end

  defp apply_ops(%{assigns: %{group: g}} = socket, ops) do
    case Store.label(ops) do
      {:ok, _batch} -> socket |> assign(last_id: g.id) |> load_group(g.id)
      {:error, reason} -> put_flash(socket, :error, inspect(reason))
    end
  end

  defp reload_after_undo(%{assigns: %{last_id: id}} = socket) do
    case id && Store.read(&Queries.load_group(&1, id)) do
      %{resolved: 0} = g -> socket |> assign(group: g) |> assign_counts()
      _ -> load_group(socket, socket.assigns.group && socket.assigns.group.id)
    end
  end

  defp load_group(socket, after_id) do
    group = Store.read(&Queries.next_duplicate_group(&1, after_id))
    socket |> assign(group: group) |> assign_counts()
  end

  defp assign_counts(socket), do: assign(socket, counts: Store.counts().duplicates)

  defp duration(nil), do: ""

  defp duration(ms) do
    s = div(ms, 1000)
    "#{div(s, 60)}:#{s |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  defp size(nil), do: ""
  defp size(b) when b < 1_048_576, do: "#{Float.round(b / 1024, 1)} KB"
  defp size(b), do: "#{Float.round(b / 1_048_576, 1)} MB"

  @impl true
  def render(assigns) do
    ~H"""
    <div id="duplicates" phx-hook="Keys">
      <h1>Duplicates</h1>
      <p :if={msg = Phoenix.Flash.get(@flash, :error)} class="error">{msg}</p>
      <% {remaining, total} = @counts %>
      <p>{remaining} / {total} remaining</p>
      <%= if @group do %>
        <h2>{@group.canonical_artist} - {@group.canonical_title}</h2>
        <table>
          <tr
            :for={{f, i} <- Enum.with_index(@group.files, 1)}
            class={if f.id == @group.primary_file_id, do: "primary"}
          >
            <td>{i}</td>
            <td>{f.path}</td>
            <td>{f.format}</td>
            <td>{f.bitrate}</td>
            <td>{f.sample_rate}</td>
            <td>{duration(f.duration_ms)}</td>
            <td>{size(f.size_bytes)}</td>
            <td>{if f.id == @group.primary_file_id, do: "★"}</td>
            <td><audio controls preload="none" src={"/audio/#{f.id}"}></audio></td>
          </tr>
        </table>
        <p>a confirm · 1-9 choose · n next · z undo · Esc home</p>
      <% else %>
        <p>Queue empty</p>
        <a href="/">Home</a>
      <% end %>
    </div>
    """
  end
end

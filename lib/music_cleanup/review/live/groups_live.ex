defmodule MusicCleanup.Review.GroupsLive do
  @moduledoc """
  Bulk review of one source directory: search a release, map the checked files
  onto its tracks (`Review.TrackMap`), apply (`Enter`) as one `Store.label/1`
  batch. `u` dismisses the checked files, `n` next directory, `z` undo,
  `Esc` home.
  """
  use Phoenix.LiveView
  @behaviour MusicCleanup.Review.Live.Keys

  alias MusicCleanup.Matcher
  alias MusicCleanup.Review.{Apply, Queries, Search, Store, TrackMap}
  alias MusicCleanup.Review.Live.Keys

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(MusicCleanup.Review.PubSub, "review")
    {:ok, socket |> assign(group: nil, last_dir: nil) |> load_group(nil)}
  end

  @impl true
  def handle_info({:review_changed, _counts}, socket), do: {:noreply, assign_counts(socket)}

  def handle_info({:search_result, :release, q, result}, %{assigns: %{query: q}} = socket) do
    case result do
      {:ok, list} -> {:noreply, assign(socket, releases: list)}
      {:error, r} -> {:noreply, put_flash(socket, :error, inspect(r))}
    end
  end

  def handle_info(
        {:search_result, :tracks, mbid, result},
        %{assigns: %{release: %{mbid_release: mbid}}} = socket
      ) do
    case result do
      {:ok, tracks} -> {:noreply, socket |> assign(tracks: tracks) |> automap()}
      {:error, r} -> {:noreply, put_flash(socket, :error, inspect(r))}
    end
  end

  def handle_info({:search_result, _, _, _}, socket), do: {:noreply, socket}

  # Task.Supervisor.async_nolink also sends {ref, result} and :DOWN.
  def handle_info({ref, _}, socket) when is_reference(ref) do
    Process.demonitor(ref, [:flush])
    {:noreply, socket}
  end

  def handle_info({:DOWN, _, _, _, _}, socket), do: {:noreply, socket}

  @impl true
  def handle_event("search", %{"q" => q}, socket), do: {:noreply, search(socket, q)}

  def handle_event("toggle", %{"id" => id}, socket) do
    id = String.to_integer(id)
    sel = socket.assigns.selected

    sel = if MapSet.member?(sel, id), do: MapSet.delete(sel, id), else: MapSet.put(sel, id)
    {:noreply, socket |> assign(selected: sel) |> automap()}
  end

  def handle_event("pick_release", %{"mbid" => mbid}, socket) do
    case Enum.find(socket.assigns.releases, &(&1.mbid_release == mbid)) do
      nil ->
        {:noreply, socket}

      r ->
        {:noreply, pick_release(socket, r)}
    end
  end

  def handle_event("remap", params, socket), do: {:noreply, remap(socket, params)}

  def handle_event("apply", params, socket),
    do: {:noreply, socket |> remap(params) |> apply_group()}

  def handle_event("key", params, socket) do
    case Keys.handle_common_key(params, socket) do
      {:handled, socket} -> {:noreply, socket}
      :unhandled -> {:noreply, key(params["key"], socket)}
    end
  end

  @impl Keys
  def item(socket), do: socket.assigns.group && socket.assigns.group.dir

  @impl Keys
  def next(socket), do: load_group(socket, cursor(socket.assigns.group))

  @impl Keys
  def after_undo(socket) do
    g = socket.assigns.group
    dir = socket.assigns.last_dir || (g && g.dir)

    case dir && Store.read(&Queries.load_dir(&1, dir)) do
      %{} = g -> show(socket, g)
      _ -> load_group(socket, nil)
    end
  end

  defp key(_k, %{assigns: %{group: nil}} = socket), do: socket
  defp key("Enter", socket), do: apply_group(socket)
  defp key("u", socket), do: dismiss(socket)

  # Digits pick the k-th release search result while there are any.
  defp key(k, %{assigns: %{releases: [_ | _] = rs}} = socket) when k in ~w(1 2 3 4 5 6 7 8 9) do
    case Enum.at(rs, String.to_integer(k) - 1) do
      nil -> socket
      r -> pick_release(socket, r)
    end
  end

  defp key(_k, socket), do: socket

  defp pick_release(socket, r) do
    Search.start(:tracks, r.mbid_release, self())
    assign(socket, release: r, tracks: [], mapping: %{})
  end

  defp search(socket, q) do
    if String.length(String.trim(q)) < 3 do
      assign(socket, query: q, releases: [])
    else
      if connected?(socket), do: Search.start(:release, q, self())
      assign(socket, query: q)
    end
  end

  defp selected_files(%{group: g, selected: sel}), do: Enum.filter(g.files, &(&1.id in sel))

  # Recomputed from scratch: toggling a file drops manual overrides.
  defp automap(%{assigns: %{tracks: []}} = socket), do: assign(socket, mapping: %{})

  defp automap(socket),
    do:
      assign(socket, mapping: TrackMap.map(selected_files(socket.assigns), socket.assigns.tracks))

  defp remap(socket, %{"track" => picks}) do
    tracks = socket.assigns.tracks

    mapping =
      Enum.reduce(picks, socket.assigns.mapping, fn {id, idx}, m ->
        track =
          case Integer.parse(idx) do
            {i, ""} -> Enum.at(tracks, i)
            _ -> nil
          end

        Map.replace(m, String.to_integer(id), track)
      end)

    assign(socket, mapping: mapping)
  end

  defp remap(socket, _), do: socket

  defp apply_group(%{assigns: %{release: nil}} = socket), do: socket

  defp apply_group(%{assigns: %{release: r, mapping: mapping}} = socket) do
    mapped = for {id, t} <- mapping, t != nil, do: {id, t}

    case {TrackMap.conflicts(mapping), mapped} do
      {[t | _], _} ->
        put_flash(socket, :error, "two files mapped to track #{number(t, socket.assigns.tracks)}")

      {[], []} ->
        put_flash(socket, :error, "no files mapped")

      {[], mapped} ->
        # Same release group for every file: one Wikidata lookup.
        us = Apply.resolve_us_date(%{mbid_release_group: r.mbid_release_group})

        ops =
          Store.read(fn db ->
            Enum.flat_map(mapped, fn {id, t} ->
              identity = identity(r, t) |> Map.put(:us_release_date, us[:us_release_date])
              Apply.identity_ops(Queries.load_review_file(db, id), identity)
            end)
          end)

        decide(socket, ops)
    end
  end

  defp identity(r, t) do
    %{
      title: t.title,
      artist_credit: t.artist_credit || r.artist_credit,
      album_artist: r.artist_credit,
      album: r.title,
      track_num: TrackMap.number(t) || t.position,
      disc_num: t.disc || 1,
      year: Matcher.extract_year(r.date),
      date: r.date,
      mbid_recording: t.mbid_recording,
      mbid_release: r.mbid_release,
      mbid_release_group: r.mbid_release_group,
      album_type: Matcher.classify_album_type(r),
      notes: "review:group",
      source: :group,
      candidate_id: nil
    }
  end

  defp dismiss(socket) do
    case MapSet.to_list(socket.assigns.selected) do
      [] ->
        socket

      ids ->
        decide(
          socket,
          for id <- ids do
            {:update, "files", id,
             %{status: "unidentifiable", needs_review: 0, review_notes: "review:dismissed"}}
          end
        )
    end
  end

  # A decision: one batch, then advance.
  defp decide(%{assigns: %{group: g}} = socket, ops) do
    case Store.label(ops) do
      {:ok, _} -> socket |> assign(last_dir: g.dir) |> clear_flash() |> load_group(cursor(g))
      {:error, reason} -> put_flash(socket, :error, inspect(reason))
    end
  end

  # The cursor is the group as shown, so a partial apply does not move it.
  defp cursor(g), do: {g.dir, length(g.files)}

  defp load_group(socket, anchor),
    do: show(socket, Store.read(&Queries.next_group(&1, anchor)))

  defp show(socket, group) do
    socket =
      socket
      |> assign(
        group: group,
        selected: MapSet.new(group[:files] || [], & &1.id),
        releases: [],
        release: nil,
        tracks: [],
        mapping: %{}
      )
      |> assign_counts()

    search(socket, prefill(group))
  end

  defp prefill(nil), do: ""

  defp prefill(%{raw_summary: s}),
    do: String.trim("#{top(s.album)} #{top(s.album_artist)}")

  defp top([{v, _} | _]), do: v
  defp top([]), do: ""

  defp assign_counts(socket), do: assign(socket, counts: Store.counts().groups)

  defp summary(s) do
    Enum.map_join([:album, :album_artist, :year], " | ", fn k ->
      "#{k}: " <> Enum.map_join(s[k], ", ", fn {v, n} -> ~s("#{v}" ×#{n}) end)
    end)
  end

  # "disc-number" once the release has more than one disc.
  defp number(t, tracks) do
    if tracks |> Enum.map(& &1.disc) |> Enum.uniq() |> length() > 1,
      do: "#{t.disc}-#{t.number}",
      else: t.number
  end

  defp mmss(nil), do: nil

  defp mmss(ms) do
    s = div(ms, 1000)
    "#{div(s, 60)}:#{s |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="groups" phx-hook="Keys" data-item={@group && @group.dir}>
      <h1>Groups</h1>
      <p :if={msg = Phoenix.Flash.get(@flash, :error)} class="error">{msg}</p>
      <% {remaining, total} = @counts %>
      <p>{remaining} / {total} remaining</p>
      <%= if @group do %>
        <h2>{@group.dir}</h2>
        <p>{length(@group.files)} files</p>
        <p id="summary">{summary(@group.raw_summary)}</p>
        <div class="columns">
          <section>
            <table id="files">
              <tr :for={f <- @group.files}>
                <td>
                  <input
                    type="checkbox"
                    phx-click="toggle"
                    phx-value-id={f.id}
                    checked={f.id in @selected}
                  />
                </td>
                <td>{f.filename}</td>
                <td>{f.raw_title}</td>
                <td>{f.raw_track_num}</td>
                <td>{mmss(f.duration_ms)}</td>
                <td>{f.clean_title || "—"}</td>
                <td>{f.confidence}</td>
                <td><audio controls preload="none" src={"/audio/#{f.id}"}></audio></td>
              </tr>
            </table>
          </section>
          <section>
            <form id="release-search" phx-change="search" phx-submit="search">
              <input
                name="q"
                value={@query}
                phx-debounce="500"
                placeholder="Search releases"
                autocomplete="off"
              />
            </form>
            <ol id="releases">
              <li
                :for={{r, i} <- Enum.with_index(@releases, 1)}
                phx-click="pick_release"
                phx-value-mbid={r.mbid_release}
              >
                <kbd :if={i <= 9}>{i}</kbd>
                {r.title} · {r.artist_credit} · {r.date} · {r.country} ·
                <span class={r.track_count == MapSet.size(@selected) && "match"}>
                  {r.track_count} tracks
                </span>
              </li>
            </ol>
            <form
              :if={@tracks != []}
              id="mapping-form"
              phx-change="remap"
              phx-submit="apply"
            >
              <table id="mapping">
                <tr :for={f <- selected_files(assigns)}>
                  <td>{f.filename}</td>
                  <td>
                    <select name={"track[#{f.id}]"}>
                      <option value=""></option>
                      <option
                        :for={{t, i} <- Enum.with_index(@tracks)}
                        value={i}
                        selected={@mapping[f.id] == t}
                      >
                        {"#{number(t, @tracks)}. #{t.title} (#{mmss(t.length_ms)})"}
                      </option>
                    </select>
                  </td>
                </tr>
              </table>
              <p :if={(c = TrackMap.conflicts(@mapping)) != []} id="conflict">
                conflict: {Enum.map_join(c, ", ", &"#{number(&1, @tracks)}. #{&1.title}")}
              </p>
              <button type="submit">Apply</button>
            </form>
          </section>
        </div>
        <p>1-9 pick release · Enter apply · u unidentifiable · n next · z undo · Esc home</p>
      <% else %>
        <p>Queue empty</p>
        <a href="/">Home</a>
      <% end %>
    </div>
    """
  end
end

defmodule Laravex.Reverb.Hub do
  @moduledoc "Channel membership, presence, and fan-out for Reverb."

  use GenServer

  @registry Laravex.Reverb.Registry

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_) do
    _ = ensure_registry()
    {:ok, %{presence: %{}, sockets: %{}}}
  end

  def ensure_registry do
    case Process.whereis(@registry) do
      pid when is_pid(pid) ->
        :ok

      nil ->
        # Always start the Registry linked to Hub (never to a short-lived subscriber).
        case Process.whereis(__MODULE__) do
          hub when is_pid(hub) and hub != self() ->
            GenServer.call(__MODULE__, :ensure_registry)

          _ ->
            start_registry!()
        end
    end
  end

  defp start_registry! do
    case Registry.start_link(keys: :duplicate, name: @registry) do
      {:ok, _} -> :ok
      {:error, {:already_started, _}} -> :ok
    end
  end

  @doc "Subscribe the calling process to a channel (must be the connection pid)."
  def subscribe(channel, meta \\ %{}) when is_map(meta) do
    ensure_registry()
    Registry.register(@registry, channel, meta)
    GenServer.call(__MODULE__, {:subscribe, channel, self(), meta})
  end

  def subscribe(channel, _socket_pid, meta) when is_map(meta) do
    # Back-compat: ignore explicit pid; registration is always for self()
    subscribe(channel, meta)
  end

  def unsubscribe(channel) do
    Registry.unregister(@registry, channel)
    GenServer.call(__MODULE__, {:unsubscribe, channel, self()})
  end

  def unsubscribe(channel, _socket_pid), do: unsubscribe(channel)

  def unsubscribe_all do
    GenServer.call(__MODULE__, {:unsubscribe_all, self()})
  end

  def unsubscribe_all(socket_pid) when is_pid(socket_pid) do
    GenServer.call(__MODULE__, {:unsubscribe_all, socket_pid})
  end

  def publish(channel, event, data, opts \\ []) do
    GenServer.cast(__MODULE__, {:publish, channel, event, data, opts})
  end

  def connections_count, do: GenServer.call(__MODULE__, :connections_count)
  def channels, do: GenServer.call(__MODULE__, :channels)
  def presence(channel), do: GenServer.call(__MODULE__, {:presence, channel})

  def register_socket(socket_id, pid) do
    GenServer.cast(__MODULE__, {:register_socket, socket_id, pid})
  end

  def unregister_socket(socket_id) do
    GenServer.cast(__MODULE__, {:unregister_socket, socket_id})
  end

  @impl true
  def handle_call(:ensure_registry, _from, state) do
    start_registry!()
    {:reply, :ok, state}
  end

  def handle_call({:subscribe, channel, pid, meta}, _from, state) do
    Process.monitor(pid)

    state =
      if String.starts_with?(channel, "presence-") do
        user = Map.get(meta, :user) || Map.get(meta, "user") || %{}
        members = Map.get(state.presence, channel, %{})

        uid =
          to_string(
            Map.get(user, "user_id") || Map.get(user, :user_id) || Map.get(user, "id") ||
              Map.get(user, :id) || :erlang.phash2(pid)
          )

        info =
          Map.get(user, "user_info") || Map.get(user, :user_info) || Map.get(user, "info") || %{}

        members = Map.put(members, uid, %{user_id: uid, user_info: info, pid: pid})

        publish_internal(
          channel,
          "pusher_internal:member_added",
          %{user_id: uid, user_info: info},
          pid
        )

        %{state | presence: Map.put(state.presence, channel, members)}
      else
        state
      end

    {:reply, :ok, state}
  end

  def handle_call({:unsubscribe, channel, pid}, _from, state) do
    state = drop_presence(state, channel, pid)
    {:reply, :ok, state}
  end

  def handle_call({:unsubscribe_all, pid}, _from, state) do
    channels =
      Registry.select(@registry, [
        {{:"$1", :"$2", :"$3"}, [{:==, :"$2", pid}], [:"$1"]}
      ])

    state =
      Enum.reduce(channels, state, fn ch, acc ->
        drop_presence(acc, ch, pid)
      end)

    {:reply, :ok, state}
  end

  def handle_call(:connections_count, _from, state) do
    {:reply, map_size(state.sockets), state}
  end

  def handle_call(:channels, _from, state) do
    keys =
      Registry.select(@registry, [{{:"$1", :_, :_}, [], [:"$1"]}])
      |> Enum.uniq()

    {:reply, keys, state}
  end

  def handle_call({:presence, channel}, _from, state) do
    members = Map.get(state.presence, channel, %{})
    hash = Map.new(members, fn {id, m} -> {id, m.user_info} end)
    {:reply, %{ids: Map.keys(members), hash: hash, count: map_size(members)}, state}
  end

  @impl true
  def handle_cast({:publish, channel, event, data, opts}, state) do
    exclude = Keyword.get(opts, :except)
    local_only? = Keyword.get(opts, :local_only, false)

    dispatch(channel, event, data, exclude)

    unless local_only? do
      Laravex.Reverb.Scaler.maybe_publish(channel, event, data, opts)
    end

    {:noreply, state}
  end

  def handle_cast({:register_socket, socket_id, pid}, state) do
    {:noreply, %{state | sockets: Map.put(state.sockets, socket_id, pid)}}
  end

  def handle_cast({:unregister_socket, socket_id}, state) do
    {:noreply, %{state | sockets: Map.delete(state.sockets, socket_id)}}
  end

  @impl true
  def handle_info({:DOWN, _ref, :process, pid, _}, state) do
    # Registry drops the dead pid's entries automatically; only clean presence/sockets.
    channels =
      Registry.select(@registry, [
        {{:"$1", :"$2", :"$3"}, [{:==, :"$2", pid}], [:"$1"]}
      ])

    state =
      Enum.reduce(channels, state, fn ch, acc ->
        drop_presence(acc, ch, pid)
      end)

    sockets = Enum.reject(state.sockets, fn {_id, p} -> p == pid end) |> Map.new()
    {:noreply, %{state | sockets: sockets}}
  end

  def handle_info(_, state), do: {:noreply, state}

  defp dispatch(channel, event, data, exclude) do
    ensure_registry()

    Registry.dispatch(@registry, channel, fn entries ->
      Enum.each(entries, fn {pid, _meta} ->
        unless pid == exclude do
          send(pid, {:reverb_event, channel, event, data})
        end
      end)
    end)
  end

  defp publish_internal(channel, event, data, except) do
    dispatch(channel, event, data, except)
  end

  defp drop_presence(state, channel, pid) do
    members = Map.get(state.presence, channel, %{})

    {uid, members} =
      Enum.reduce(members, {nil, members}, fn {id, m}, {found, acc} ->
        if m.pid == pid do
          {id, Map.delete(acc, id)}
        else
          {found, acc}
        end
      end)

    if uid do
      publish_internal(channel, "pusher_internal:member_removed", %{user_id: uid}, pid)
    end

    presence =
      if map_size(members) == 0 do
        Map.delete(state.presence, channel)
      else
        Map.put(state.presence, channel, members)
      end

    %{state | presence: presence}
  end
end

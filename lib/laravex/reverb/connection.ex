defmodule Laravex.Reverb.Connection do
  @moduledoc "Per-socket Pusher protocol handler."

  alias Laravex.Reverb.{Hub, Websocket}
  alias Laravex.Support.JSON

  def start(socket, opts \\ []) do
    spawn(fn -> run(socket, opts) end)
  end

  defp run(socket, _opts) do
    socket_id = "#{System.system_time(:millisecond)}.#{:erlang.unique_integer([:positive])}"
    Hub.register_socket(socket_id, self())

    send_event(socket, "pusher:connection_established", %{
      socket_id: socket_id,
      activity_timeout: 120
    })

    loop(socket, %{socket_id: socket_id, buffer: ""})
  end

  defp loop(socket, state) do
    receive do
      {:tcp, ^socket, data} ->
        buffer = state.buffer <> data
        {frames, rest} = Websocket.decode(buffer)
        state = Enum.reduce(frames, %{state | buffer: rest}, &handle_frame(socket, &1, &2))
        :inet.setopts(socket, active: :once)
        loop(socket, state)

      {:tcp_closed, ^socket} ->
        cleanup(state)

      {:tcp_error, ^socket, _} ->
        cleanup(state)

      {:reverb_register, channel, meta} ->
        Laravex.Reverb.Hub.ensure_registry()
        Registry.register(Laravex.Reverb.Registry, channel, meta)
        loop(socket, state)

      {:reverb_event, channel, event, data} ->
        send_channel_event(socket, channel, event, data)
        loop(socket, state)

      :close ->
        cleanup(state)
        :gen_tcp.close(socket)
    after
      120_000 ->
        send_event(socket, "pusher:ping", %{})
        loop(socket, state)
    end
  end

  defp handle_frame(socket, %{ping?: true, payload: payload}, state) do
    :gen_tcp.send(socket, Websocket.encode_pong(payload))
    state
  end

  defp handle_frame(_socket, %{pong?: true}, state), do: state

  defp handle_frame(_socket, %{close?: true}, state) do
    send(self(), :close)
    state
  end

  defp handle_frame(socket, %{text?: true, payload: payload}, state) do
    case JSON.decode(payload) do
      {:ok, %{"event" => event} = msg} ->
        handle_pusher(socket, event, msg, state)

      _ ->
        state
    end
  end

  defp handle_frame(_socket, _frame, state), do: state

  defp handle_pusher(socket, "pusher:ping", _msg, state) do
    send_event(socket, "pusher:pong", %{})
    state
  end

  defp handle_pusher(socket, "pusher:subscribe", msg, state) do
    channel = Map.get(msg, "channel") || get_in(msg, ["data", "channel"])
    data = Map.get(msg, "data") || %{}
    data = if is_binary(data), do: decode_data(data), else: data

    cond do
      is_nil(channel) ->
        state

      String.starts_with?(channel, "private-") or String.starts_with?(channel, "presence-") ->
        auth = Map.get(data, "auth") || Map.get(msg, "auth")
        cfg = Laravex.Broadcasting.PusherAuth.reverb_config()
        channel_data = Map.get(data, "channel_data")

        expected =
          Laravex.Broadcasting.PusherAuth.socket_auth(
            cfg.key,
            cfg.secret,
            state.socket_id,
            channel,
            channel_data
          )

        if auth == expected do
          user =
            if is_binary(channel_data) do
              case JSON.decode(channel_data) do
                {:ok, u} -> u
                _ -> %{}
              end
            else
              %{}
            end

          Hub.subscribe(channel, %{user: user})

          if String.starts_with?(channel, "presence-") do
            presence = Hub.presence(channel)

            send_channel_event(socket, channel, "pusher_internal:subscription_succeeded", %{
              presence: presence
            })
          else
            send_channel_event(socket, channel, "pusher_internal:subscription_succeeded", %{})
          end
        else
          send_event(socket, "pusher:error", %{message: "Invalid auth", code: 4009})
        end

        state

      true ->
        Hub.subscribe(channel, %{})
        send_channel_event(socket, channel, "pusher_internal:subscription_succeeded", %{})
        state
    end
  end

  defp handle_pusher(_socket, "pusher:unsubscribe", msg, state) do
    channel = Map.get(msg, "channel") || get_in(msg, ["data", "channel"])
    if is_binary(channel), do: Hub.unsubscribe(channel)
    state
  end

  defp handle_pusher(socket, event, msg, state) do
    # Client events: client-*
    if String.starts_with?(event, "client-") do
      channel = Map.get(msg, "channel")
      data = Map.get(msg, "data")

      if is_binary(channel) do
        Hub.publish(channel, event, data, except: self())
      end
    else
      send_event(socket, "pusher:error", %{message: "Unknown event", code: 4000})
    end

    state
  end

  defp send_event(socket, event, data) do
    payload =
      JSON.encode!(%{
        "event" => event,
        "data" => JSON.encode!(data)
      })

    :gen_tcp.send(socket, Websocket.encode_text(payload))
  end

  defp send_channel_event(socket, channel, event, data) do
    payload =
      JSON.encode!(%{
        "event" => event,
        "channel" => channel,
        "data" => if(is_binary(data), do: data, else: JSON.encode!(data))
      })

    :gen_tcp.send(socket, Websocket.encode_text(payload))
  end

  defp decode_data(bin) do
    case JSON.decode(bin) do
      {:ok, map} -> map
      _ -> %{}
    end
  end

  defp cleanup(state) do
    Hub.unsubscribe_all(self())
    Hub.unregister_socket(state.socket_id)
    :ok
  end
end

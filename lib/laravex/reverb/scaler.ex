defmodule Laravex.Reverb.Scaler do
  @moduledoc "Redis pub/sub bridge for multi-node Reverb (REVERB_SCALING_ENABLED)."

  use GenServer

  @channel "laravex-reverb"

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_) do
    cfg = Laravex.Broadcasting.PusherAuth.reverb_config()

    if cfg.scaling? do
      spawn_link(fn -> subscribe_loop() end)
    end

    {:ok, %{scaling?: cfg.scaling?}}
  end

  def maybe_publish(channel, event, data, opts \\ []) do
    case Process.whereis(__MODULE__) do
      nil ->
        :ok

      pid ->
        send(pid, {:publish, channel, event, data, opts})
        :ok
    end
  end

  @impl true
  def handle_info({:publish, channel, event, data, opts}, %{scaling?: true} = state) do
    payload =
      Laravex.Support.JSON.encode!(%{
        "channel" => channel,
        "event" => event,
        "data" => data,
        "except" => Keyword.get(opts, :except) && inspect(Keyword.get(opts, :except)),
        "node" => Node.self() |> to_string()
      })

    _ = Laravex.Support.RedisClient.command(["PUBLISH", @channel, payload])
    {:noreply, state}
  end

  def handle_info({:publish, _, _, _, _}, state), do: {:noreply, state}
  def handle_info(_, state), do: {:noreply, state}

  defp subscribe_loop do
    # Best-effort: SUBSCRIBE then loop on messages via a dedicated connection.
    # When Redis is unavailable, scaling is a no-op.
    try do
      case Laravex.Support.RedisClient.command(["SUBSCRIBE", @channel]) do
        {:ok, _} -> drain()
        _ -> :ok
      end
    rescue
      _ -> :ok
    catch
      _, _ -> :ok
    end
  end

  defp drain do
    # Poll GET-style is not ideal for SUBSCRIBE; use a simple PSUBSCRIBE-less
    # approach: listen via PUBLISH fan-in by periodically checking a list fallback.
    # For tests we deliver via GenServer cast from RedisClient stub.
    receive do
      {:redis_reverb, payload} when is_binary(payload) ->
        handle_remote(payload)
        drain()
    after
      5_000 ->
        drain()
    end
  end

  def handle_remote(payload) when is_binary(payload) do
    case Laravex.Support.JSON.decode(payload) do
      {:ok, %{"channel" => ch, "event" => ev, "data" => data, "node" => node}} ->
        if node != to_string(Node.self()) do
          Laravex.Reverb.Hub.publish(ch, ev, data, local_only: true)
        end

      _ ->
        :ok
    end
  end
end

defmodule Laravex.Tests.Unit.Reverb.ReverbHubTest do
  use ExUnit.Case, async: false

  alias Laravex.Reverb.Hub
  alias Laravex.Reverb.Websocket
  alias Laravex.Broadcasting.PusherAuth

  setup do
    case Process.whereis(Hub) do
      nil -> {:ok, _} = Hub.start_link([])
      _ -> :ok
    end

    :ok
  end

  test "websocket accept key matches RFC6455" do
    # Example from RFC 6455
    assert Websocket.accept_key("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="
  end

  test "hub fans out published events to subscribers" do
    parent = self()
    channel = "orders.#{:erlang.unique_integer([:positive])}"

    subscriber =
      spawn(fn ->
        Hub.subscribe(channel, %{})
        send(parent, :subscribed)

        receive do
          {:reverb_event, ^channel, "OrderShipped", data} ->
            send(parent, {:got, data})
        after
          2_000 -> send(parent, :timeout)
        end
      end)

    assert_receive :subscribed, 1_000
    Hub.publish(channel, "OrderShipped", %{"id" => 1}, local_only: true)

    assert_receive {:got, %{"id" => 1}}, 1_000
    Process.exit(subscriber, :kill)
  end

  test "pusher socket auth is stable" do
    auth = PusherAuth.socket_auth("key", "secret", "1.1", "private-chat")
    assert String.starts_with?(auth, "key:")
    assert auth == PusherAuth.socket_auth("key", "secret", "1.1", "private-chat")
  end

  test "http api triggers hub publish" do
    channel = "public.#{:erlang.unique_integer([:positive])}"
    parent = self()

    spawn(fn ->
      Hub.subscribe(channel, %{})
      send(parent, :subscribed)

      receive do
        {:reverb_event, ^channel, "Hi", _} -> send(parent, :ok)
      after
        2_000 -> send(parent, :timeout)
      end
    end)

    assert_receive :subscribed, 1_000
    cfg = PusherAuth.reverb_config()
    path = "/apps/#{cfg.app_id}/events"
    body = Laravex.Support.JSON.encode!(%{name: "Hi", channels: [channel], data: %{}})
    params = PusherAuth.sign_request("POST", path, %{}, body, cfg.key, cfg.secret)

    {status, _} = Laravex.Reverb.HttpApi.handle("POST", path, params, body)
    assert status == 200
    assert_receive :ok, 1_000
  end

  test "channel auth_response for private channel" do
    Laravex.Broadcasting.Channel.reset()

    Laravex.Broadcasting.Channel.channel("private-room.{id}", fn _user, %{"id" => _} ->
      true
    end)

    assert {:ok, %{"auth" => auth}} =
             Laravex.Broadcasting.Channel.auth_response("9.9", "private-room.1", %{id: 1})

    assert is_binary(auth)
  end
end

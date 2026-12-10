defmodule Laravex.Tests.Unit.Broadcasting.PusherDriverTest do
  use ExUnit.Case, async: true

  alias Laravex.Broadcasting.PusherAuth
  alias Laravex.Broadcasting.Resolver

  test "resolver maps pusher and reverb drivers" do
    assert Resolver.module("pusher") == Laravex.Broadcasting.Drivers.Pusher
    assert Resolver.module("reverb") == Laravex.Broadcasting.Drivers.Reverb
  end

  test "sign_request includes auth_signature and body_md5" do
    body = ~s({"name":"x","channels":["a"],"data":"{}"})
    params = PusherAuth.sign_request("POST", "/apps/1/events", %{}, body, "key", "secret")

    assert params["auth_key"] == "key"
    assert is_binary(params["auth_signature"])
    assert is_binary(params["body_md5"])
    assert params["auth_version"] == "1.0"
  end

  test "verify_request accepts matching signature" do
    body = "{}"
    params = PusherAuth.sign_request("POST", "/apps/1/events", %{}, body, "k", "s")
    assert PusherAuth.verify_request("POST", "/apps/1/events", params, body, "k", "s")
    refute PusherAuth.verify_request("POST", "/apps/1/events", params, body, "k", "wrong")
  end
end

defmodule Tests.Unit.Http.Middleware.TrustProxiesTest do
  use ExUnit.Case, async: false

  alias Laravex.Http.Request
  alias Laravex.Http.Middleware.TrustProxies

  setup do
    Process.delete(:laravex_client_ip)
    prev_env = Application.get_env(:laravex, :env, %{})

    on_exit(fn ->
      Application.put_env(:laravex, :env, prev_env)
      Process.delete(:laravex_client_ip)
    end)

    %{prev_env: prev_env}
  end

  test "wildcard trusts only the calling peer", %{prev_env: prev_env} do
    Application.put_env(:laravex, :env, Map.put(prev_env, "TRUSTED_PROXIES", "*"))

    req =
      struct(Request,
        peer: "10.0.0.1",
        headers: %{"x-forwarded-for" => "203.0.113.9"}
      )

    assert {:ok, _} = TrustProxies.handle(req, [])
    assert Process.get(:laravex_client_ip) == "203.0.113.9"

    Process.delete(:laravex_client_ip)

    req2 = struct(Request, peer: nil, headers: %{"x-forwarded-for" => "203.0.113.9"})
    assert {:ok, _} = TrustProxies.handle(req2, [])
    assert is_nil(Process.get(:laravex_client_ip))
  end

  test "valid X-Forwarded-Prefix is kept", %{prev_env: prev_env} do
    Application.put_env(:laravex, :env, Map.put(prev_env, "TRUSTED_PROXIES", "*"))

    req =
      struct(Request,
        peer: "10.0.0.1",
        headers: %{"x-forwarded-prefix" => "prefix"}
      )

    assert {:ok, out} = TrustProxies.handle(req, [])
    assert out.headers["x-forwarded-prefix"] == "/prefix"
    assert Process.get(:laravex_forwarded_prefix) == "/prefix"
  end

  test "invalid X-Forwarded-Prefix is ignored", %{prev_env: prev_env} do
    Application.put_env(:laravex, :env, Map.put(prev_env, "TRUSTED_PROXIES", "*"))

    req =
      struct(Request,
        peer: "10.0.0.1",
        headers: %{"x-forwarded-prefix" => "//evil.example"}
      )

    assert {:ok, out} = TrustProxies.handle(req, [])
    refute Map.has_key?(out.headers, "x-forwarded-prefix")
    assert is_nil(Process.get(:laravex_forwarded_prefix))
  end
end

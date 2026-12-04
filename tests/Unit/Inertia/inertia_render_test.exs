defmodule Laravex.Tests.Unit.Inertia.InertiaRenderTest do
  use ExUnit.Case, async: false

  alias Laravex.Http.Request
  alias Laravex.Http.Response
  alias Laravex.Inertia
  alias Laravex.Support.JSON

  setup do
    Inertia.flush_shared()
    Process.delete(:laravex_request)
    :ok
  end

  test "render returns Inertia JSON when X-Inertia is set" do
    request = Request.capture("GET", "/welcome", %{"x-inertia" => "true"})
    Process.put(:laravex_request, request)

    Inertia.share(%{"auth" => %{"user" => nil}})
    %Response{} = resp = Inertia.render("Welcome", %{"appName" => "Laravex"})

    assert resp.status == 200
    assert Enum.any?(resp.headers, fn {k, v} -> k == "x-inertia" and v == "true" end)

    {:ok, body} = JSON.decode(resp.body)
    assert body["component"] == "Welcome"
    assert body["props"]["appName"] == "Laravex"
    assert body["props"]["auth"]["user"] == nil
    assert body["url"] == "/welcome"
    assert is_binary(body["version"])
  end

  test "render returns HTML shell without X-Inertia when root view exists" do
    base = System.tmp_dir!() |> Path.join("laravex_inertia_#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join([base, "resources", "views"]))

    File.write!(Path.join([base, "resources", "views", "app.blade.php"]), """
    <html><body>@inertia</body></html>
    """)

    :persistent_term.put({Laravex.Foundation.Application, :instance}, %{
      base_path: base,
      middleware: Laravex.Http.Middleware.new(),
      exceptions: Laravex.Foundation.Exceptions.new(),
      health: "/up"
    })

    request = Request.capture("GET", "/")
    Process.put(:laravex_request, request)

    %Response{} = resp = Inertia.render("Welcome", %{"appName" => "Test"})
    assert resp.status == 200
    assert String.contains?(resp.body, "data-page=")
    assert String.contains?(resp.body, "Welcome")

    File.rm_rf!(base)
  end

  test "partial reload keeps only requested props" do
    request =
      Request.capture("GET", "/dash", %{
        "x-inertia" => "true",
        "x-inertia-partial-data" => "appName,only",
        "x-inertia-partial-component" => "Welcome"
      })

    Process.put(:laravex_request, request)
    Inertia.share(%{"shared" => true})

    %Response{} =
      resp =
      Inertia.render("Welcome", %{
        "appName" => "Laravex",
        "only" => 1,
        "secret" => "nope"
      })

    {:ok, body} = JSON.decode(resp.body)
    assert Map.keys(body["props"]) |> Enum.sort() == ["appName", "only"]
    refute Map.has_key?(body["props"], "secret")
    refute Map.has_key?(body["props"], "shared")
  end

  test "installed? detects config/inertia.exs" do
    base =
      System.tmp_dir!() |> Path.join("laravex_inertia_cfg_#{System.unique_integer([:positive])}")

    File.mkdir_p!(Path.join(base, "config"))
    File.write!(Path.join(base, "config/inertia.exs"), "%{\"stack\" => \"react\"}\n")
    assert Inertia.installed?(base)
    File.rm_rf!(base)
  end
end

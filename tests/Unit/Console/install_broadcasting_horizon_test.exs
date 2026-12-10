defmodule Laravex.Tests.Unit.Console.InstallBroadcastingHorizonTest do
  use ExUnit.Case, async: false

  setup do
    base = System.tmp_dir!() |> Path.join("laravex_bh_#{System.unique_integer([:positive])}")
    File.mkdir_p!(base)
    prev = :persistent_term.get({Laravex.Foundation.Application, :instance}, nil)

    :persistent_term.put({Laravex.Foundation.Application, :instance}, %{
      base_path: base,
      middleware: Laravex.Http.Middleware.new(),
      exceptions: Laravex.Foundation.Exceptions.new(),
      health: "/up"
    })

    on_exit(fn ->
      File.rm_rf!(base)

      if prev do
        :persistent_term.put({Laravex.Foundation.Application, :instance}, prev)
      else
        :persistent_term.erase({Laravex.Foundation.Application, :instance})
      end
    end)

    %{base: base}
  end

  test "install:broadcasting writes reverb and pusher config", %{base: base} do
    assert :ok = Laravex.Install.broadcasting()
    cfg = File.read!(Path.join(base, "config/broadcasting.exs"))
    assert String.contains?(cfg, "reverb")
    assert String.contains?(cfg, "pusher")
    assert File.exists?(Path.join(base, "routes/broadcasting.ex"))
    assert File.exists?(Path.join(base, "config/reverb.exs"))
  end

  test "install:horizon writes dashboard and routes", %{base: base} do
    assert :ok = Laravex.Install.horizon()
    assert File.exists?(Path.join(base, "config/horizon.exs"))
    assert File.exists?(Path.join([base, "resources", "views", "horizon", "dashboard.blade.php"]))
    assert File.exists?(Path.join(base, "routes/horizon.ex"))
    assert Laravex.Horizon.installed?()
  end
end

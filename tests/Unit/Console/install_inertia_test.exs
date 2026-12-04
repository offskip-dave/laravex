defmodule Laravex.Tests.Unit.Console.InstallInertiaTest do
  use ExUnit.Case, async: false

  setup do
    base = System.tmp_dir!() |> Path.join("laravex_install_#{System.unique_integer([:positive])}")
    File.mkdir_p!(base)
    File.mkdir_p!(Path.join(base, "routes"))

    File.write!(Path.join(base, "routes/web.ex"), """
    defmodule Routes.Web do
      def register, do: :ok
    end
    """)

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

  test "install:inertia --react scaffolds files", %{base: base} do
    assert :ok = Laravex.Install.inertia(["--react"])

    assert File.exists?(Path.join(base, "config/inertia.exs"))
    assert File.exists?(Path.join(base, "package.json"))
    assert File.exists?(Path.join(base, "vite.config.js"))
    assert File.exists?(Path.join([base, "resources", "js", "app.tsx"]))
    assert File.exists?(Path.join([base, "resources", "js", "Pages", "Welcome.tsx"]))
    assert File.exists?(Path.join([base, "resources", "views", "app.blade.php"]))
    assert Laravex.Inertia.installed?(base)

    web = File.read!(Path.join(base, "routes/web.ex"))
    assert String.contains?(web, "Laravex.Inertia.render")
  end

  test "install:inertia --vue scaffolds vue entry", %{base: base} do
    assert :ok = Laravex.Install.inertia(["--vue"])
    assert File.exists?(Path.join([base, "resources", "js", "Pages", "Welcome.vue"]))
    assert File.exists?(Path.join([base, "resources", "js", "app.js"]))
  end

  test "starter-kit --blade keeps Blade auth views", %{base: base} do
    assert :ok = Laravex.Install.starter_kit(["--blade"])
    assert File.exists?(Path.join(base, "resources/views/auth/login.blade.php"))
    assert File.exists?(Path.join(base, "routes/auth.ex"))
    refute File.exists?(Path.join(base, "config/inertia.exs"))
  end

  test "starter-kit --react installs inertia auth pages", %{base: base} do
    assert :ok = Laravex.Install.starter_kit(["--react"])
    assert File.exists?(Path.join(base, "config/inertia.exs"))
    assert File.exists?(Path.join([base, "resources", "js", "Pages", "Auth", "Login.tsx"]))
    assert File.exists?(Path.join(base, "routes/auth.ex"))

    controller = File.read!(Path.join(base, "app/Http/Controllers/auth_controller.ex"))
    assert String.contains?(controller, "Laravex.Inertia.render")
  end
end

defmodule Tests.Unit.Http.Middleware.MiddlewareConfigurationTest do
  use ExUnit.Case, async: true

  alias Laravex.Http.Middleware

  test "replace, insert_before, and insert_after mutate the stack" do
    m =
      Middleware.new()
      |> Middleware.replace(Laravex.Http.Middleware.TrimStrings, [
        Laravex.Http.Middleware.TrimStrings,
        :custom_a
      ])
      |> Middleware.insert_before("web", Laravex.Http.Middleware.VerifyCsrfToken, :before_csrf)
      |> Middleware.insert_after("web", Laravex.Http.Middleware.VerifyCsrfToken, :after_csrf)

    assert :custom_a in Middleware.global(m)

    web = Middleware.web_group(m)
    csrf_idx = Enum.find_index(web, &(&1 == Laravex.Http.Middleware.VerifyCsrfToken))
    assert Enum.at(web, csrf_idx - 1) == :before_csrf
    assert Enum.at(web, csrf_idx + 1) == :after_csrf
  end
end

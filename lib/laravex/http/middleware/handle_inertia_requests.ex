defmodule Laravex.Http.Middleware.HandleInertiaRequests do
  @moduledoc """
  Shares auth / flash / errors with Inertia and validates asset version.

  Appended to the `web` group when Inertia is installed.
  """

  alias Laravex.Http.Request
  alias Laravex.Http.Response

  def handle(%Request{} = request, _opts) do
    share_defaults(request)

    if Laravex.Inertia.inertia_request?(request) do
      client_version = Request.header(request, "x-inertia-version")
      server_version = Laravex.Inertia.version()

      if is_binary(client_version) and client_version != "" and client_version != server_version do
        response =
          Response.new(409, "", [
            {"x-inertia-location", request.path || "/"},
            {"vary", "X-Inertia"}
          ])

        {:halt, response}
      else
        {:ok, request}
      end
    else
      {:ok, request}
    end
  end

  defp share_defaults(request) do
    user =
      try do
        case Laravex.Auth.Guard.user(request) do
          %{id: id, email: email, name: name} ->
            %{"id" => id, "email" => email, "name" => name}

          %{id: id} = u ->
            %{"id" => id, "email" => Map.get(u, :email), "name" => Map.get(u, :name)}

          _ ->
            nil
        end
      rescue
        _ -> nil
      end

    flash = request.flash || %{}
    errors = request.errors || %{}

    Laravex.Inertia.share(%{
      "auth" => %{"user" => user},
      "flash" => %{
        "success" => Map.get(flash, "success") || Map.get(flash, "status"),
        "error" => Map.get(flash, "error")
      },
      "errors" => errors
    })
  end
end

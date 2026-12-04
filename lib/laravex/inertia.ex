defmodule Laravex.Inertia do
  @moduledoc """
  Inertia.js adapter: render SPA pages as JSON (`X-Inertia`) or the root Blade shell.
  """

  alias Laravex.Http.Request
  alias Laravex.Http.Response

  @share_key :laravex_inertia_shared
  @root_view "app"

  @doc "Merge shared props for subsequent Inertia renders (request-scoped)."
  def share(map) when is_map(map) do
    merged = Map.merge(shared(), stringify(map))
    Process.put(@share_key, merged)
    :ok
  end

  def share(key, value), do: share(%{to_string(key) => value})

  def shared, do: Process.get(@share_key, %{})

  @doc "Clear shared props (tests / request end)."
  def flush_shared, do: Process.delete(@share_key)

  @doc """
  Render an Inertia page.

  When the request has `X-Inertia: true`, returns Inertia JSON.
  Otherwise returns the root Blade view (`resources/views/app.blade.php`) with the page payload.
  """
  def render(component, props \\ %{}) when is_binary(component) do
    request = Process.get(:laravex_request) || Request.capture("GET", "/")
    page = page_payload(component, props, request)

    if inertia_request?(request) do
      page = maybe_partial(page, request)

      Response.json(page)
      |> Response.with_header("x-inertia", "true")
      |> Response.with_header("vary", "X-Inertia")
      |> maybe_version_header(page)
    else
      Laravex.View.make(@root_view, %{"page" => page})
    end
  end

  @doc "Whether Inertia scaffolding is present for this app."
  def installed?(base \\ nil) do
    base = base || Laravex.Foundation.Application.base_path()

    File.exists?(Path.join(base, "config/inertia.exs")) or
      Enum.any?(
        ["app.tsx", "app.jsx", "app.vue", "app.js"],
        fn name ->
          path = Path.join([base, "resources", "js", name])
          File.exists?(path) and inertia_marker?(path)
        end
      )
  end

  def version do
    case Laravex.Config.Repository.get("inertia.version") do
      v when is_binary(v) and v != "" ->
        v

      _ ->
        base = Laravex.Foundation.Application.base_path()
        manifest = Path.join(base, "public/build/manifest.json")

        if File.exists?(manifest) do
          :crypto.hash(:md5, File.read!(manifest)) |> Base.encode16(case: :lower)
        else
          "dev"
        end
    end
  end

  def inertia_request?(%Request{} = request) do
    String.downcase(to_string(Request.header(request, "x-inertia") || "")) in ["true", "1"]
  end

  def inertia_request?(_), do: false

  def page_payload(component, props, request) do
    merged_props =
      shared()
      |> Map.merge(stringify(props))

    %{
      "component" => component,
      "props" => merged_props,
      "url" => request_url(request),
      "version" => version()
    }
  end

  defp maybe_partial(page, request) do
    partial = Request.header(request, "x-inertia-partial-data")
    only_component = Request.header(request, "x-inertia-partial-component")

    if is_binary(partial) and partial != "" and
         (is_nil(only_component) or only_component == page["component"]) do
      keys =
        partial
        |> String.split(",", trim: true)
        |> Enum.map(&String.trim/1)

      props =
        Map.new(keys, fn key ->
          {key, Map.get(page["props"], key)}
        end)

      Map.put(page, "props", props)
    else
      page
    end
  end

  defp maybe_version_header(response, page) do
    Response.with_header(response, "x-inertia-version", to_string(page["version"]))
  end

  defp request_url(%Request{} = request) do
    path = request.path || "/"
    query = request.query || %{}

    if map_size(query) > 0 do
      path <>
        "?" <>
        URI.encode_query(Map.new(query, fn {k, v} -> {to_string(k), to_string(v)} end))
    else
      path
    end
  end

  defp stringify(map) when is_map(map) do
    Map.new(map, fn {k, v} -> {to_string(k), v} end)
  end

  defp inertia_marker?(path) do
    case File.read(path) do
      {:ok, contents} ->
        String.contains?(contents, "createInertiaApp") or
          String.contains?(contents, "@inertiajs/") or
          String.contains?(contents, "laravex-inertia")

      _ ->
        false
    end
  end
end

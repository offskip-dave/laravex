defmodule Laravex.Http.Middleware do
  @moduledoc """
  Middleware registry and pipeline (web/api groups).
  """

  defstruct groups: %{
              "web" => [
                Laravex.Http.Middleware.PreventRequestsDuringMaintenance,
                Laravex.Http.Middleware.EncryptCookies,
                Laravex.Http.Middleware.AddQueuedCookies,
                Laravex.Http.Middleware.StartSession,
                Laravex.Http.Middleware.AuthenticateSession,
                Laravex.Http.Middleware.MethodOverride,
                Laravex.Http.Middleware.ShareErrors,
                Laravex.Http.Middleware.ShareFlash,
                Laravex.Http.Middleware.VerifyCsrfToken,
                Laravex.Http.Middleware.SubstituteBindings
              ],
              "api" => [
                Laravex.Http.Middleware.EnsureFrontendRequestsAreStateful,
                Laravex.Http.Middleware.PreventRequestsDuringMaintenance,
                {Laravex.Http.Middleware.ThrottleRequests, [limiter: "api"]},
                Laravex.Http.Middleware.SubstituteBindings
              ]
            },
            global: [
              Laravex.Http.Middleware.TrustProxies,
              Laravex.Http.Middleware.TrustHosts,
              Laravex.Http.Middleware.HandleCors,
              Laravex.Http.Middleware.TrimStrings,
              Laravex.Http.Middleware.ConvertEmptyStringsToNull
            ],
            aliases: %{},
            csrf_except: []

  def new, do: %__MODULE__{}

  def append_to_group(%__MODULE__{} = middleware, group, plug) do
    groups = Map.update(middleware.groups, group, [plug], fn existing -> existing ++ [plug] end)
    %{middleware | groups: groups}
  end

  def prepend_to_group(%__MODULE__{} = middleware, group, plug) do
    groups = Map.update(middleware.groups, group, [plug], fn existing -> [plug | existing] end)
    %{middleware | groups: groups}
  end

  def append_global(%__MODULE__{} = middleware, plug) do
    %{middleware | global: middleware.global ++ [plug]}
  end

  def prepend_global(%__MODULE__{} = middleware, plug) do
    %{middleware | global: [plug | middleware.global]}
  end

  @doc "Replace a global middleware entry with one or more plugs (Laravel `replace`, array-aware)."
  def replace(%__MODULE__{} = middleware, search, replace) do
    %{middleware | global: replace_in_list(middleware.global, search, replace)}
  end

  @doc "Replace a middleware entry inside a group."
  def replace_in_group(%__MODULE__{} = middleware, group, search, replace) do
    groups =
      Map.update(middleware.groups, to_string(group), List.wrap(replace), fn existing ->
        replace_in_list(existing, search, replace)
      end)

    %{middleware | groups: groups}
  end

  @doc "Insert a plug before another in a group (Laravel `insertBefore`)."
  def insert_before(%__MODULE__{} = middleware, group, relative, plug) do
    groups =
      Map.update(middleware.groups, to_string(group), [plug], fn existing ->
        insert_relative(existing, relative, plug, :before)
      end)

    %{middleware | groups: groups}
  end

  @doc "Insert a plug after another in a group (Laravel `insertAfter`)."
  def insert_after(%__MODULE__{} = middleware, group, relative, plug) do
    groups =
      Map.update(middleware.groups, to_string(group), [plug], fn existing ->
        insert_relative(existing, relative, plug, :after)
      end)

    %{middleware | groups: groups}
  end

  @doc "Remove a plug from a group."
  def remove_from_group(%__MODULE__{} = middleware, group, plug) do
    groups =
      Map.update(middleware.groups, to_string(group), [], fn existing ->
        Enum.reject(existing, &plug_matches?(&1, plug))
      end)

    %{middleware | groups: groups}
  end

  defp replace_in_list(list, search, replace) do
    replacements = List.wrap(replace)

    Enum.flat_map(list, fn plug ->
      if plug_matches?(plug, search), do: replacements, else: [plug]
    end)
  end

  defp insert_relative(list, relative, plug, :before) do
    case Enum.find_index(list, &plug_matches?(&1, relative)) do
      nil -> list ++ [plug]
      idx -> List.insert_at(list, idx, plug)
    end
  end

  defp insert_relative(list, relative, plug, :after) do
    case Enum.find_index(list, &plug_matches?(&1, relative)) do
      nil -> list ++ [plug]
      idx -> List.insert_at(list, idx + 1, plug)
    end
  end

  defp plug_matches?({mod, _opts}, search), do: plug_matches?(mod, search)
  defp plug_matches?(mod, {search, _opts}), do: plug_matches?(mod, search)
  defp plug_matches?(mod, search) when is_atom(mod) and is_atom(search), do: mod == search
  defp plug_matches?(mod, search) when is_atom(mod), do: to_string(mod) == to_string(search)
  defp plug_matches?(_, _), do: false

  def global(%__MODULE__{} = m), do: m.global || []
  def web_group(%__MODULE__{} = m), do: Map.get(m.groups, "web", [])
  def api_group(%__MODULE__{} = m), do: Map.get(m.groups, "api", [])

  def run(request, plugs) when is_list(plugs) do
    Enum.reduce_while(plugs, {:ok, request}, fn plug, {:ok, req} ->
      case apply_plug(plug, req) do
        {:ok, next} -> {:cont, {:ok, next}}
        {:halt, resp} -> {:halt, {:halt, resp}}
        %Laravex.Http.Response{} = resp -> {:halt, {:halt, resp}}
      end
    end)
  end

  def run_web(request, %__MODULE__{} = middleware), do: run(request, web_group(middleware))

  @doc "Drop plugs from a pipeline when their alias or module name is in `skip`."
  def without(plugs, skip) when is_list(plugs) and is_list(skip) do
    skip = MapSet.new(skip, &normalize_skip_token/1)
    Enum.reject(plugs, &plug_skipped?(&1, skip))
  end

  defp normalize_skip_token(v) when is_atom(v), do: Atom.to_string(v) |> normalize_skip_token()
  defp normalize_skip_token(v) when is_binary(v), do: String.trim(v)

  defp plug_skipped?({mod, _opts}, skip), do: mod_skipped?(mod, skip)
  defp plug_skipped?(mod, skip) when is_atom(mod), do: mod_skipped?(mod, skip)
  defp plug_skipped?(_, _), do: false

  defp mod_skipped?(mod, skip) do
    full = Atom.to_string(mod)
    short = full |> String.split(".") |> List.last()

    MapSet.member?(skip, full) or MapSet.member?(skip, short) or
      MapSet.member?(skip, alias_for_module(mod))
  end

  defp alias_for_module(Laravex.Http.Middleware.Authenticate), do: "auth"
  defp alias_for_module(Laravex.Http.Middleware.RedirectIfAuthenticated), do: "guest"
  defp alias_for_module(Laravex.Http.Middleware.EnsureEmailIsVerified), do: "verified"
  defp alias_for_module(Laravex.Http.Middleware.VerifyCsrfToken), do: "csrf"
  defp alias_for_module(Laravex.Http.Middleware.ValidateSignature), do: "signed"
  defp alias_for_module(_), do: ""

  def resolve_alias(name) when is_atom(name), do: {name, []}

  def resolve_alias(name) when is_binary(name) do
    {alias_name, arg} =
      case String.split(name, ":", parts: 2) do
        [a, rest] -> {a, rest}
        [a] -> {a, nil}
      end

    case alias_name do
      "auth" ->
        {Laravex.Http.Middleware.Authenticate, json: arg == "api"}

      "guest" ->
        {Laravex.Http.Middleware.RedirectIfAuthenticated, []}

      "verified" ->
        {Laravex.Http.Middleware.EnsureEmailIsVerified, []}

      "password.confirm" ->
        {Laravex.Http.Middleware.RequirePasswordConfirmation, []}

      "signed" ->
        {Laravex.Http.Middleware.ValidateSignature, []}

      "cache.headers" ->
        {Laravex.Http.Middleware.SetCacheHeaders,
         Laravex.Http.Middleware.SetCacheHeaders.parse_arg(arg)}

      "can" ->
        {ability, resource} =
          case String.split(arg || "", ",", parts: 2) do
            [ab, res] -> {String.trim(ab), String.trim(res)}
            [ab] -> {String.trim(ab), nil}
          end

        {Laravex.Http.Middleware.Authorize, ability: ability, resource: resource}

      "ability" ->
        {Laravex.Http.Middleware.CheckTokenAbility, ability: arg || ""}

      "abilities" ->
        list =
          (arg || "")
          |> String.split(",", trim: true)
          |> Enum.map(&String.trim/1)

        {Laravex.Http.Middleware.CheckTokenAbility, abilities: list}

      "sanctum.stateful" ->
        {Laravex.Http.Middleware.EnsureFrontendRequestsAreStateful, []}

      "throttle" ->
        opts =
          cond do
            is_nil(arg) or arg == "" ->
              [max: 60, decay: 1]

            String.contains?(arg, ",") ->
              case String.split(arg, ",", parts: 2) do
                [m, d] ->
                  [
                    max: String.to_integer(String.trim(m)),
                    decay: String.to_integer(String.trim(d))
                  ]

                [m] ->
                  [max: String.to_integer(String.trim(m)), decay: 1]
              end

            Regex.match?(~r/^\d+$/, arg) ->
              [max: String.to_integer(arg), decay: 1]

            true ->
              [limiter: arg]
          end

        {Laravex.Http.Middleware.ThrottleRequests, opts}

      other ->
        {Module.concat([other]), []}
    end
  end

  defp apply_plug({plug, opts}, request) when is_atom(plug),
    do: plug.handle(request, List.wrap(opts) |> normalize_opts())

  defp apply_plug(plug, request) when is_atom(plug), do: plug.handle(request, [])
  defp apply_plug(plug, request) when is_function(plug, 1), do: plug.(request)

  defp normalize_opts(opts) when is_list(opts) do
    if Keyword.keyword?(opts), do: opts, else: []
  end
end

defmodule Laravex.Http.Middleware.EncryptCookies do
  @moduledoc """
  Decrypt inbound cookies when `session.encrypt` is true (or value looks sealed).
  Encrypt outbound Set-Cookie values in `terminate/2`.
  """

  def handle(request, _opts) do
    encrypt? = truthy?(Laravex.Config.Repository.get("session.encrypt", false))

    sealed =
      Map.new(request.cookies, fn {k, v} ->
        if encrypt? or looks_encrypted?(v) do
          {k, try_decrypt(v)}
        else
          {k, v}
        end
      end)

    {:ok, %{request | cookies: sealed}}
  end

  def terminate(_request, %Laravex.Http.Response{} = response) do
    if truthy?(Laravex.Config.Repository.get("session.encrypt", false)) do
      cookies =
        Enum.map(response.cookies, fn cookie ->
          case String.split(cookie, "=", parts: 2) do
            [name, rest] ->
              {value, attrs} =
                case String.split(rest, ";", parts: 2) do
                  [v, a] -> {URI.decode(String.trim(v)), a}
                  [v] -> {URI.decode(String.trim(v)), nil}
                end

              if looks_encrypted?(value) do
                cookie
              else
                sealed = Laravex.Encryption.Crypt.encrypt(value)

                if attrs,
                  do: "#{name}=#{URI.encode(sealed)};#{attrs}",
                  else: "#{name}=#{URI.encode(sealed)}"
              end

            _ ->
              cookie
          end
        end)

      %{response | cookies: cookies}
    else
      response
    end
  end

  defp looks_encrypted?(v) do
    s = to_string(v)
    # AES-GCM payloads from Crypt are base64 (often start with iv+tag bytes → varied)
    byte_size(s) > 40 and match?({:ok, _}, Base.decode64(s))
  end

  defp try_decrypt(v) do
    Laravex.Encryption.Crypt.decrypt(v)
  rescue
    _ -> v
  end

  defp truthy?(v), do: v in [true, "true", 1, "1"]
end

defmodule Laravex.Http.Middleware.AuthenticateSession do
  @moduledoc "Hydrate user from session or remember-me cookie; sync login_web."

  def handle(request, _opts) do
    user = request.user || Laravex.Auth.Guard.user(request)

    request =
      cond do
        is_nil(user) ->
          %{request | user: nil}

        Map.get(request.session, "login_web") == user.id ->
          %{request | user: user}

        true ->
          request
          |> Laravex.Session.Store.put("login_web", user.id)
          |> Map.put(:user, user)
      end

    {:ok, request}
  end
end

defmodule Laravex.Http.Middleware.ShareErrors do
  @moduledoc "Shares validation/flash errors from the session onto the request."

  def handle(request, _opts) do
    errors = Map.get(request.session, "_errors", %{})
    old = Map.get(request.session, "_old", %{})

    session =
      request.session
      |> Map.delete("_errors")
      |> Map.delete("_old")

    {:ok, %{request | errors: errors, old: old, session: session}}
  end
end

defmodule Laravex.Http.Middleware.ShareFlash do
  @moduledoc """
  Ages flash bag onto `request.flash` for one request (Laravel ShareErrorsFromSession flash).

  Moves `_flash.new` → `_flash.old` (consumed), clears `_flash.new`, merges `flash.now`.
  """

  def handle(request, _opts) do
    session = Laravex.Session.Store.age_flash(request.session)
    bag = Laravex.Session.Store.flash_bag(session)
    now = Process.get(:laravex_flash_now, %{})
    flash = Map.merge(bag["old"] || %{}, now)

    {:ok, %{request | flash: flash, session: session}}
  end
end

defmodule Laravex.Http.Middleware.MethodOverride do
  @moduledoc "Honor `_method` spoofing on POST (Laravel method field)."

  def handle(%{method: "POST"} = request, _opts) do
    case Map.get(request.params, "_method") || Map.get(request.params, :_method) do
      nil ->
        {:ok, request}

      method when is_binary(method) ->
        {:ok, %{request | method: String.upcase(method)}}

      _ ->
        {:ok, request}
    end
  end

  def handle(request, _opts), do: {:ok, request}
end

defmodule Laravex.Http.Middleware.SubstituteBindings do
  @moduledoc """
  Resolves route parameters that look like model bindings.
  Convention: `{user}` → App.Models.User.find(id) when that module exists.
  Missing models raise `Laravex.Database.ModelNotFoundException` (404).
  """

  def handle(request, _opts) do
    bindings =
      Enum.reduce(request.route_params || %{}, %{}, fn {key, value}, acc ->
        case resolve_binding(key, value) do
          :skip -> acc
          model -> Map.put(acc, key, model)
        end
      end)

    params =
      Enum.reduce(bindings, request.params, fn {key, model}, acc ->
        Map.put(acc, key, model)
      end)

    {:ok,
     %{request | params: params, route_params: Map.merge(request.route_params || %{}, bindings)}}
  end

  defp resolve_binding(_key, value) when is_map(value), do: :skip

  defp resolve_binding(key, value) do
    case model_module(key) do
      nil ->
        :skip

      mod ->
        case mod.find(value) do
          nil ->
            raise Laravex.Database.ModelNotFoundException, model: mod, id: value

          model ->
            model
        end
    end
  end

  defp model_module(key) do
    mod_name = "App.Models." <> Macro.camelize(to_string(key))

    try do
      mod = String.to_existing_atom("Elixir." <> mod_name)

      if function_exported?(mod, :find, 1), do: mod, else: nil
    rescue
      ArgumentError ->
        mod = Module.concat([mod_name])

        case Code.ensure_loaded(mod) do
          {:module, ^mod} ->
            if function_exported?(mod, :find, 1), do: mod, else: nil

          _ ->
            nil
        end
    end
  end
end

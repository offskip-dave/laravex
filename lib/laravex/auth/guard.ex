defmodule Laravex.Auth.Guard do
  @moduledoc "Session authentication guard with remember-me and rehash-on-login."

  @remember_cookie "remember_web"

  def attempt(credentials, request) when is_map(credentials) do
    remember? = truthy?(credentials["remember"] || credentials[:remember])

    case validate_credentials(credentials) do
      {:ok, user} ->
        model = Laravex.Config.Repository.get("auth.providers.users.model", App.Models.User)
        password = credentials["password"] || credentials[:password]
        user = maybe_rehash(user, password, model)
        request = login(user, request, remember: remember?)
        {:ok, user, request}

      :error ->
        {:error, :invalid}
    end
  end

  @doc "Validate credentials without logging in (Laravel `validate`)."
  def validate_credentials(credentials) when is_map(credentials) do
    email = credentials["email"] || credentials[:email]
    password = credentials["password"] || credentials[:password]
    model = Laravex.Config.Repository.get("auth.providers.users.model", App.Models.User)

    case model.find_by_email(email) do
      nil ->
        :error

      user ->
        if Laravex.Hashing.Hash.check(password, user.password), do: {:ok, user}, else: :error
    end
  end

  def login(user, request, opts \\ []) do
    remember? = Keyword.get(opts, :remember, false)

    request =
      request
      |> Laravex.Session.Store.regenerate()
      |> Laravex.Session.Store.put("login_web", user.id)
      |> Map.put(:user, user)

    if remember?, do: issue_remember_cookie(user, request), else: request
  end

  def login_using_id(id, request, opts \\ []) do
    model = Laravex.Config.Repository.get("auth.providers.users.model", App.Models.User)

    case model.find(id) do
      nil -> {:error, :invalid}
      user -> {:ok, user, login(user, request, opts)}
    end
  end

  @doc "Log the user in for this request only (Laravel `once`)."
  def once(user, request) do
    Process.put(:laravex_acting_as, user)
    %{request | user: user}
  end

  def once_using_id(id, request) do
    model = Laravex.Config.Repository.get("auth.providers.users.model", App.Models.User)

    case model.find(id) do
      nil -> {:error, :invalid}
      user -> {:ok, user, once(user, request)}
    end
  end

  def logout(request) do
    user = user(request)

    if user && Map.get(user, :remember_token) do
      model = Laravex.Config.Repository.get("auth.providers.users.model", App.Models.User)
      model.save(%{user | remember_token: nil})
    end

    request
    |> Laravex.Session.Store.put("login_web", nil)
    |> Laravex.Session.Store.regenerate()
    |> clear_remember_cookie()
    |> Map.put(:user, nil)
  end

  def user(%{user: %{} = user}), do: user

  def user(%{session: session} = request) do
    case Process.get(:laravex_acting_as) do
      %{id: _} = acting ->
        acting

      _ ->
        case Map.get(session, "login_web") do
          nil ->
            via_remember(request)

          id ->
            model = Laravex.Config.Repository.get("auth.providers.users.model", App.Models.User)
            model.find(id)
        end
    end
  end

  def user(_), do: Process.get(:laravex_acting_as)

  def check?(request), do: user(request) != nil

  def guest?(request), do: not check?(request)

  def id(request) do
    case user(request) do
      %{id: id} -> id
      _ -> nil
    end
  end

  def authorize(user, ability, resource \\ nil) do
    Laravex.Auth.Gate.authorize(user, ability, resource)
  end

  def allows?(user, ability, resource \\ nil) do
    Laravex.Auth.Gate.allows?(user, ability, resource)
  end

  def denies?(user, ability, resource \\ nil), do: not allows?(user, ability, resource)

  def remember_cookie_name, do: @remember_cookie

  defp maybe_rehash(user, password, model) do
    if Laravex.Hashing.Hash.needs_rehash?(user.password) do
      model.save(%{user | password: Laravex.Hashing.Hash.make(password)})
    else
      user
    end
  end

  defp via_remember(request) do
    case Map.get(request.cookies || %{}, @remember_cookie) do
      nil ->
        nil

      raw ->
        case decode_remember(raw) do
          {id, token} ->
            model = Laravex.Config.Repository.get("auth.providers.users.model", App.Models.User)

            case model.find(id) do
              %{remember_token: ^token} = user when is_binary(token) and token != "" ->
                user

              _ ->
                nil
            end

          _ ->
            nil
        end
    end
  end

  defp issue_remember_cookie(user, request) do
    model = Laravex.Config.Repository.get("auth.providers.users.model", App.Models.User)
    token = Laravex.Support.Helpers.str_random(60)
    user = model.save(%{user | remember_token: token})
    value = encode_remember(user.id, token)
    Process.put(:laravex_remember_cookie, {value, true})
    %{request | user: user}
  end

  defp clear_remember_cookie(request) do
    Process.put(:laravex_remember_cookie, {"", false})
    request
  end

  defp encode_remember(id, token) do
    Base.encode64("#{id}|#{token}")
  end

  defp decode_remember(raw) do
    case Base.decode64(to_string(raw)) do
      {:ok, decoded} ->
        case String.split(decoded, "|", parts: 2) do
          [id, token] -> {id, token}
          _ -> nil
        end

      _ ->
        nil
    end
  rescue
    _ -> nil
  end

  defp truthy?(v), do: v in [true, "true", "1", 1, "on", "yes"]
end

defmodule Laravex.Auth.Gate do
  @moduledoc "Gate + policy registry (Laravel Gate / Policy conventions)."

  defmodule UserGate do
    @moduledoc "User-scoped Gate proxy (Laravel `Gate::forUser`)."
    defstruct [:user]

    def allows?(%__MODULE__{user: user}, ability, resource \\ nil),
      do: Laravex.Auth.Gate.allows?(user, ability, resource)

    def denies?(%__MODULE__{user: user}, ability, resource \\ nil),
      do: Laravex.Auth.Gate.denies?(user, ability, resource)

    def authorize(%__MODULE__{user: user}, ability, resource \\ nil),
      do: Laravex.Auth.Gate.authorize(user, ability, resource)

    def inspect(%__MODULE__{user: user}, ability, resource \\ nil),
      do: Laravex.Auth.Gate.inspect(user, ability, resource)

    def any?(%__MODULE__{user: user}, abilities, resource \\ nil),
      do: Laravex.Auth.Gate.any?(user, abilities, resource)

    def none?(%__MODULE__{user: user}, abilities, resource \\ nil),
      do: Laravex.Auth.Gate.none?(user, abilities, resource)
  end

  @table :laravex_gates
  @before_key :laravex_gate_before
  @after_key :laravex_gate_after

  def ensure do
    if :ets.whereis(@table) == :undefined do
      try do
        _ = :ets.new(@table, [:named_table, :public, :set])
        :ok
      rescue
        ArgumentError -> :ok
      end
    else
      :ok
    end
  end

  def define(ability, fun) when is_atom(ability) or is_binary(ability) do
    ensure()
    :ets.insert(@table, {to_string(ability), fun})
    :ok
  end

  @doc "Remove a defined ability (Laravel `Gate::forget`)."
  def forget(ability) when is_atom(ability) or is_binary(ability) do
    ensure()
    :ets.delete(@table, to_string(ability))
    :ok
  end

  @doc "Alias of `forget/1` (Laravel `Gate::undefine`)."
  def undefine(ability), do: forget(ability)

  @doc "Register a global before callback. Return true/false to short-circuit, nil to continue."
  def before(fun) when is_function(fun, 3) or is_function(fun, 2) do
    callbacks = Process.get(@before_key, [])
    Process.put(@before_key, callbacks ++ [fun])
    :ok
  end

  @doc """
  Register a global after callback `(user, ability, result, resource) -> result`.

  Named `after_check/1` because Elixir reserves `after`.
  """
  def after_check(fun) when is_function(fun, 4) or is_function(fun, 3) do
    callbacks = Process.get(@after_key, [])
    Process.put(@after_key, callbacks ++ [fun])
    :ok
  end

  def allows?(user, ability, resource \\ nil) do
    ensure()

    case run_before(user, ability, resource) do
      :continue ->
        result = check_ability(user, ability, resource)
        run_after(user, ability, result, resource)

      forced when is_boolean(forced) ->
        run_after(user, ability, forced, resource)
    end
  end

  def denies?(user, ability, resource \\ nil), do: not allows?(user, ability, resource)

  def any?(user, abilities, resource \\ nil) when is_list(abilities) do
    Enum.any?(abilities, &allows?(user, &1, resource))
  end

  def none?(user, abilities, resource \\ nil) when is_list(abilities) do
    Enum.all?(abilities, &denies?(user, &1, resource))
  end

  def authorize(user, ability, resource \\ nil) do
    if allows?(user, ability, resource) do
      :ok
    else
      raise Laravex.Http.HttpException, status: 403, message: "This action is unauthorized."
    end
  end

  @doc "Inspect an authorization decision (Laravel `Gate::inspect`)."
  def inspect(user, ability, resource \\ nil) do
    allowed? = allows?(user, ability, resource)

    %{
      allowed?: allowed?,
      message: if(allowed?, do: nil, else: "This action is unauthorized."),
      code: if(allowed?, do: 200, else: 403),
      ability: to_string(ability)
    }
  end

  @doc "Gate scoped to a user (Laravel `Gate::forUser`)."
  def for_user(user), do: %UserGate{user: user}

  defp check_ability(user, ability, resource) do
    case :ets.lookup(@table, to_string(ability)) do
      [{_, fun}] when is_function(fun, 2) ->
        truthy?(fun.(user, resource))

      [{_, fun}] when is_function(fun, 1) ->
        truthy?(fun.(user))

      [] ->
        Laravex.Auth.Policy.allows?(user, ability, resource)
    end
  end

  defp run_before(user, ability, resource) do
    Enum.reduce_while(Process.get(@before_key, []), :continue, fn fun, _ ->
      result =
        cond do
          is_function(fun, 3) -> fun.(user, ability, resource)
          is_function(fun, 2) -> fun.(user, ability)
          true -> nil
        end

      case result do
        true -> {:halt, true}
        false -> {:halt, false}
        _ -> {:cont, :continue}
      end
    end)
  end

  defp run_after(user, ability, result, resource) do
    Enum.reduce(Process.get(@after_key, []), result, fn fun, acc ->
      cond do
        is_function(fun, 4) ->
          case fun.(user, ability, acc, resource) do
            r when is_boolean(r) -> r
            _ -> acc
          end

        is_function(fun, 3) ->
          case fun.(user, ability, acc) do
            r when is_boolean(r) -> r
            _ -> acc
          end

        true ->
          acc
      end
    end)
  end

  defp truthy?(true), do: true
  defp truthy?(false), do: false
  defp truthy?(nil), do: false
  defp truthy?(_), do: true
end

defmodule Laravex.Auth.Token do
  @moduledoc """
  API token store (Sanctum-like) — SQLite `personal_access_tokens` with ETS cache.

  Abilities: `create(user, "api", ["posts:read", "posts:write"])` or `["*"]`.
  Check via `token_can?/1` / `token_can?/2` after bearer boot.
  """

  @table :laravex_api_tokens
  @abilities_key :laravex_current_token_abilities

  def ensure do
    if :ets.whereis(@table) == :undefined do
      try do
        _ = :ets.new(@table, [:named_table, :public, :set])
        :ok
      rescue
        ArgumentError -> :ok
      end
    else
      :ok
    end

    ensure_table()
    :ok
  end

  def create(user, name \\ "default", abilities \\ ["*"], opts \\ []) do
    ensure()
    plain = Laravex.Support.Helpers.str_random(40)
    hash = hash_token(plain)
    now = DateTime.utc_now() |> DateTime.to_iso8601()
    abilities = normalize_abilities(abilities)

    expires_at =
      normalize_expires(Keyword.get(opts, :expires_at) || Keyword.get(opts, :expires_in))

    meta = %{user_id: user.id, name: name, abilities: abilities, expires_at: expires_at}
    :ets.insert(@table, {hash, meta})

    if table_ready?() do
      Laravex.Database.Query.insert("personal_access_tokens", %{
        "tokenable_type" => "App.Models.User",
        "tokenable_id" => user.id,
        "name" => name,
        "token" => hash,
        "abilities" => encode_abilities(abilities),
        "expires_at" => expires_at,
        "created_at" => now,
        "updated_at" => now
      })
    end

    %{
      "plainTextToken" => plain,
      "accessToken" => hash,
      "abilities" => abilities,
      "expires_at" => expires_at
    }
  end

  def find_user(plain_token) when is_binary(plain_token) do
    case find(plain_token) do
      %{user: user, abilities: abilities} ->
        Process.put(@abilities_key, abilities)
        user

      nil ->
        Process.delete(@abilities_key)
        nil
    end
  end

  def find(plain_token) when is_binary(plain_token) do
    ensure()
    hash = hash_token(plain_token)
    model = Laravex.Config.Repository.get("auth.providers.users.model", App.Models.User)

    case lookup_token(hash) do
      nil ->
        nil

      %{user_id: id, abilities: abilities, expires_at: expires_at} = meta ->
        if expired?(expires_at) do
          revoke_hash(hash)
          nil
        else
          touch_last_used(hash)

          case model.find(id) do
            nil ->
              nil

            user ->
              %{
                user: user,
                abilities: abilities || ["*"],
                token: hash,
                expires_at: Map.get(meta, :expires_at)
              }
          end
        end
    end
  end

  def revoke(plain_or_hash) when is_binary(plain_or_hash) do
    ensure()

    hash =
      if String.length(plain_or_hash) == 64 and Regex.match?(~r/^[a-f0-9]+$/, plain_or_hash) do
        plain_or_hash
      else
        hash_token(plain_or_hash)
      end

    revoke_hash(hash)
    :ok
  end

  def prune_expired do
    ensure()
    now = DateTime.utc_now() |> DateTime.to_iso8601()

    if table_ready?() do
      Laravex.Database.Connection.execute(
        "DELETE FROM personal_access_tokens WHERE expires_at IS NOT NULL AND expires_at <= ?",
        [now]
      )
    end

    if :ets.whereis(@table) != :undefined do
      :ets.tab2list(@table)
      |> Enum.each(fn
        {hash, %{expires_at: exp}} -> if expired?(exp), do: :ets.delete(@table, hash)
        _ -> :ok
      end)
    else
      :ok
    end
  end

  defp lookup_token(hash) do
    case :ets.lookup(@table, hash) do
      [{_, meta}] when is_map(meta) ->
        meta

      [] ->
        if table_ready?() do
          case Laravex.Database.Query.table("personal_access_tokens")
               |> Laravex.Database.Query.where("token", hash)
               |> Laravex.Database.Query.first() do
            %{"tokenable_id" => id} = row ->
              meta = %{
                user_id: id,
                name: row["name"] || "db",
                abilities: decode_abilities(row["abilities"]),
                expires_at: row["expires_at"]
              }

              :ets.insert(@table, {hash, meta})
              meta

            _ ->
              nil
          end
        else
          nil
        end
    end
  end

  defp touch_last_used(hash) do
    now = DateTime.utc_now() |> DateTime.to_iso8601()

    if table_ready?() do
      Laravex.Database.Connection.execute(
        "UPDATE personal_access_tokens SET last_used_at = ?, updated_at = ? WHERE token = ?",
        [now, now, hash]
      )
    end

    :ok
  rescue
    _ -> :ok
  end

  defp revoke_hash(hash) do
    if :ets.whereis(@table) != :undefined, do: :ets.delete(@table, hash)

    if table_ready?() do
      Laravex.Database.Connection.execute("DELETE FROM personal_access_tokens WHERE token = ?", [
        hash
      ])
    end

    :ok
  rescue
    _ -> :ok
  end

  defp expired?(nil), do: false
  defp expired?(""), do: false

  defp expired?(expires_at) when is_binary(expires_at) do
    case DateTime.from_iso8601(expires_at) do
      {:ok, dt, _} -> DateTime.compare(dt, DateTime.utc_now()) != :gt
      _ -> false
    end
  end

  defp expired?(%DateTime{} = dt), do: DateTime.compare(dt, DateTime.utc_now()) != :gt
  defp expired?(_), do: false

  defp normalize_expires(nil), do: nil
  defp normalize_expires(%DateTime{} = dt), do: DateTime.to_iso8601(dt)

  defp normalize_expires(seconds) when is_integer(seconds) and seconds > 0 do
    DateTime.utc_now() |> DateTime.add(seconds, :second) |> DateTime.to_iso8601()
  end

  defp normalize_expires(iso) when is_binary(iso), do: iso
  defp normalize_expires(_), do: nil

  @doc "Whether the current bearer token (or given abilities) allows `ability`."
  def token_can?(ability) when is_binary(ability) or is_atom(ability) do
    can?(Process.get(@abilities_key), ability)
  end

  def token_can?(abilities, ability) when is_list(abilities) do
    can?(abilities, ability)
  end

  def current_abilities, do: Process.get(@abilities_key)

  def can?(abilities, ability) do
    ability = to_string(ability)
    list = normalize_abilities(abilities)
    ability in list or "*" in list
  end

  defp normalize_abilities(nil), do: ["*"]
  defp normalize_abilities("*"), do: ["*"]
  defp normalize_abilities(["*"]), do: ["*"]
  defp normalize_abilities(list) when is_list(list), do: Enum.map(list, &to_string/1)
  defp normalize_abilities(other) when is_binary(other), do: decode_abilities(other)
  defp normalize_abilities(_), do: []

  defp encode_abilities(["*"]), do: "*"
  defp encode_abilities(list) when is_list(list), do: Laravex.Support.JSON.encode!(list)

  defp decode_abilities(nil), do: ["*"]
  defp decode_abilities("*"), do: ["*"]

  defp decode_abilities(json) when is_binary(json) do
    case Laravex.Support.JSON.decode(json) do
      {:ok, list} when is_list(list) -> Enum.map(list, &to_string/1)
      _ -> if json == "*", do: ["*"], else: [json]
    end
  end

  defp hash_token(plain), do: :crypto.hash(:sha256, plain) |> Base.encode16(case: :lower)

  defp ensure_table do
    unless table_ready?() do
      Laravex.Database.Connection.execute("""
      CREATE TABLE IF NOT EXISTS personal_access_tokens (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        tokenable_type TEXT NOT NULL,
        tokenable_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        token TEXT NOT NULL UNIQUE,
        abilities TEXT,
        last_used_at TEXT,
        expires_at TEXT,
        created_at TEXT,
        updated_at TEXT
      )
      """)
    end
  rescue
    _ -> :ok
  end

  defp table_ready? do
    Laravex.Database.Schema.has_table?("personal_access_tokens")
  rescue
    _ -> false
  end
end

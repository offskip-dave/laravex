defmodule Laravex.Database.Schema do
  @moduledoc "Laravel Schema facade for creating/dropping/altering tables."

  def create(table, fun) when is_binary(table) and is_function(fun, 1) do
    blueprint = Laravex.Database.Blueprint.new(table) |> then(fun)

    Enum.each(Laravex.Database.Blueprint.statements(blueprint), fn sql ->
      Laravex.Database.Connection.execute(sql)
    end)
  end

  @doc "Alter an existing table (SQLite-friendly ADD COLUMN / CREATE INDEX)."
  def table(name, fun) when is_binary(name) and is_function(fun, 1), do: alter(name, fun)

  def alter(table, fun) when is_binary(table) and is_function(fun, 1) do
    blueprint =
      table
      |> Laravex.Database.Blueprint.new()
      |> Map.put(:mode, :alter)
      |> then(fun)

    Enum.each(Laravex.Database.Blueprint.alter_statements(blueprint), fn sql ->
      Laravex.Database.Connection.execute(sql)
    end)
  end

  def drop_if_exists(table) when is_binary(table) do
    Laravex.Database.Connection.execute("DROP TABLE IF EXISTS #{table}")
  end

  def rename(from, to) when is_binary(from) and is_binary(to) do
    Laravex.Database.Connection.execute("ALTER TABLE #{from} RENAME TO #{to}")
  end

  def has_table?(table) do
    # Schema existence checks use the write connection so sticky replicas
    # do not miss tables created earlier in the same request (#62754).
    rows =
      case Laravex.Database.Connection.adapter_name() do
        name when name in ["mysql", "mariadb"] ->
          Laravex.Database.Connection.query_write(
            "SELECT TABLE_NAME AS name FROM information_schema.tables WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?",
            [table]
          )

        name when name in ["pgsql", "postgres"] ->
          Laravex.Database.Connection.query_write(
            "SELECT tablename AS name FROM pg_tables WHERE tablename = ?",
            [table]
          )

        _ ->
          Laravex.Database.Connection.query_write(
            "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
            [table]
          )
      end

    rows != []
  end

  def has_column?(table, column) do
    rows = Laravex.Database.Connection.query_write("PRAGMA table_info(#{table})")
    Enum.any?(rows, fn row -> Map.get(row, "name") == to_string(column) end)
  rescue
    _ -> false
  end

  def has_index?(table, index_name) do
    rows =
      Laravex.Database.Connection.query_write(
        "SELECT name FROM sqlite_master WHERE type='index' AND tbl_name=? AND name=?",
        [table, index_name]
      )

    rows != []
  rescue
    _ -> false
  end

  @doc "Drop SQLite shadow tables from a schema dump (newer sqlite3 shells) (#62727)."
  def strip_sqlite_shadow_tables(sql) when is_binary(sql) do
    sql
    |> String.split("\n")
    |> Enum.reject(fn line ->
      Regex.match?(
        ~r/CREATE\s+(VIRTUAL\s+)?TABLE\s+.*_(data|idx|content|docsize|config)\b/i,
        line
      ) or
        Regex.match?(~r/INSERT\s+INTO\s+.*_(data|idx|content|docsize|config)\b/i, line)
    end)
    |> Enum.join("\n")
  end
end

defmodule Laravex.Database.Blueprint do
  defstruct table: nil, columns: [], indexes: [], mode: :create, drops: [], foreign_drops: []

  def new(table), do: %__MODULE__{table: table, mode: :create}

  def id(bp), do: add(bp, "id INTEGER PRIMARY KEY AUTOINCREMENT")
  def string(bp, name, opts \\ []), do: col(bp, name, "TEXT", opts)
  def text(bp, name, opts \\ []), do: col(bp, name, "TEXT", opts)
  def long_text(bp, name, opts \\ []), do: col(bp, name, "TEXT", opts)
  def medium_text(bp, name, opts \\ []), do: col(bp, name, "TEXT", opts)
  def integer(bp, name, opts \\ []), do: col(bp, name, "INTEGER", opts)
  def big_integer(bp, name, opts \\ []), do: col(bp, name, "INTEGER", opts)
  def unsigned_integer(bp, name, opts \\ []), do: col(bp, name, "INTEGER", opts)
  def unsigned_small_integer(bp, name, opts \\ []), do: col(bp, name, "INTEGER", opts)
  def boolean(bp, name, opts \\ []), do: col(bp, name, "INTEGER", opts)
  def timestamp(bp, name, opts \\ []), do: col(bp, name, "TEXT", opts)

  def timestamps(bp),
    do: bp |> string("created_at", nullable: true) |> string("updated_at", nullable: true)

  def remember_token(bp), do: string(bp, "remember_token", nullable: true)
  def foreign_id(bp, name, opts \\ []), do: col(bp, name, "INTEGER", opts)

  @doc """
  Add an inline SQLite `REFERENCES` clause to the last column (Laravel `constrained`).

      foreign_id(bp, "user_id") |> constrained("users")
  """
  def constrained(bp, table \\ nil, opts \\ []) do
    case bp.columns do
      [] ->
        bp

      [last | rest] ->
        column = column_name_from_sql(last)
        table = table || infer_referenced_table(column)
        ref_col = Keyword.get(opts, :column, "id")
        on_delete = references_on_delete(Keyword.get(opts, :on_delete))

        updated =
          last <>
            " REFERENCES #{table}(#{ref_col})" <>
            on_delete

        %{bp | columns: [updated | rest]}
    end
  end

  @doc "Record a foreign key drop (SQLite cannot drop FK inline; no-op on alter)."
  def drop_foreign(bp, column) do
    col = to_string(column)
    %{bp | foreign_drops: [col | bp.foreign_drops]}
  end

  @doc "Add `deleted_at` nullable timestamp for Eloquex soft deletes."
  def soft_deletes(bp, column \\ "deleted_at") do
    timestamp(bp, column, nullable: true)
  end

  @doc """
  Morph columns `{name}_type` + `{name}_id` with a composite index.

      Blueprint.morphs(bp, \"taggable\")
  """
  def morphs(bp, name, opts \\ []) do
    name = to_string(name)
    index? = Keyword.get(opts, :index, true)

    bp
    |> string("#{name}_type")
    |> integer("#{name}_id")
    |> then(fn b -> if index?, do: index(b, ["#{name}_type", "#{name}_id"]), else: b end)
  end

  def nullable_morphs(bp, name, opts \\ []) do
    name = to_string(name)
    index? = Keyword.get(opts, :index, true)

    bp
    |> string("#{name}_type", nullable: true)
    |> integer("#{name}_id", nullable: true)
    |> then(fn b -> if index?, do: index(b, ["#{name}_type", "#{name}_id"]), else: b end)
  end

  def uuid_morphs(bp, name, opts \\ []) do
    name = to_string(name)
    index? = Keyword.get(opts, :index, true)

    bp
    |> string("#{name}_type")
    |> string("#{name}_id")
    |> then(fn b -> if index?, do: index(b, ["#{name}_type", "#{name}_id"]), else: b end)
  end

  def drop_column(bp, columns) do
    cols = columns |> List.wrap() |> Enum.map(&to_string/1)
    %{bp | drops: bp.drops ++ cols}
  end

  def index(bp, columns, name \\ nil) do
    cols = columns |> List.wrap() |> Enum.map(&to_string/1)
    iname = name || "#{bp.table}_#{Enum.join(cols, "_")}_index"
    %{bp | indexes: [{iname, cols, false} | bp.indexes]}
  end

  def unique(bp, columns, name \\ nil) do
    cols = columns |> List.wrap() |> Enum.map(&to_string/1)
    iname = name || "#{bp.table}_#{Enum.join(cols, "_")}_unique"
    %{bp | indexes: [{iname, cols, true} | bp.indexes]}
  end

  def to_sql(%__MODULE__{table: table, columns: columns}) do
    "CREATE TABLE IF NOT EXISTS #{table} (#{Enum.join(Enum.reverse(columns), ", ")})"
  end

  def statements(%__MODULE__{} = bp) do
    [to_sql(bp) | Enum.map(Enum.reverse(bp.indexes), &index_sql(bp.table, &1))]
  end

  def alter_statements(%__MODULE__{} = bp) do
    adds =
      bp.columns
      |> Enum.reverse()
      |> Enum.map(fn col_sql -> "ALTER TABLE #{bp.table} ADD COLUMN #{col_sql}" end)

    drops =
      Enum.map(bp.drops, fn col -> "ALTER TABLE #{bp.table} DROP COLUMN #{col}" end)

    indexes = Enum.map(Enum.reverse(bp.indexes), &index_sql(bp.table, &1))
    adds ++ drops ++ indexes
  end

  defp index_sql(table, {name, cols, unique?}) do
    unique = if unique?, do: "UNIQUE ", else: ""
    "CREATE #{unique}INDEX IF NOT EXISTS #{name} ON #{table} (#{Enum.join(cols, ", ")})"
  end

  defp col(bp, name, type, opts) do
    nullable = Keyword.get(opts, :nullable, false)
    primary = Keyword.get(opts, :primary, false)
    unique = Keyword.get(opts, :unique, false)

    sql =
      "#{name} #{type}" <>
        if(primary, do: " PRIMARY KEY", else: "") <>
        if(nullable or primary, do: "", else: " NOT NULL") <>
        if(unique, do: " UNIQUE", else: "") <>
        inline_references(opts, name)

    bp = add(bp, sql)

    cond do
      Keyword.get(opts, :index, false) -> index(bp, [name])
      true -> bp
    end
  end

  defp add(bp, sql), do: %{bp | columns: [sql | bp.columns]}

  defp inline_references(opts, column_name) do
    cond do
      ref = Keyword.get(opts, :references) ->
        ref_col = Keyword.get(opts, :column, "id")
        on_delete = references_on_delete(Keyword.get(opts, :on_delete))
        " REFERENCES #{ref}(#{ref_col})" <> on_delete

      Keyword.get(opts, :constrained) == true ->
        table = infer_referenced_table(column_name)
        ref_col = Keyword.get(opts, :column, "id")
        on_delete = references_on_delete(Keyword.get(opts, :on_delete))
        " REFERENCES #{table}(#{ref_col})" <> on_delete

      is_binary(Keyword.get(opts, :constrained)) ->
        table = Keyword.get(opts, :constrained)
        ref_col = Keyword.get(opts, :column, "id")
        on_delete = references_on_delete(Keyword.get(opts, :on_delete))
        " REFERENCES #{table}(#{ref_col})" <> on_delete

      true ->
        ""
    end
  end

  defp references_on_delete(nil), do: ""

  defp references_on_delete(action) when is_atom(action),
    do: " ON DELETE #{String.upcase(to_string(action))}"

  defp references_on_delete(action) when is_binary(action),
    do: " ON DELETE #{String.upcase(action)}"

  defp column_name_from_sql(sql) do
    sql |> String.split(" ", parts: 2) |> List.first() |> to_string()
  end

  defp infer_referenced_table(column) do
    column = to_string(column)

    base =
      cond do
        String.ends_with?(column, "_id") -> String.replace_suffix(column, "_id", "")
        true -> column
      end

    base <> "s"
  end
end

defmodule Laravex.Filesystem.Storage do
  @moduledoc "Filesystem disks facade (local driver)."

  def disk(name \\ nil) do
    name = to_string(name || Laravex.Config.Repository.get("filesystems.default", "local"))
    disks = Laravex.Config.Repository.get("filesystems.disks", %{})
    cfg = Map.get(disks, name) || Map.get(disks, String.to_atom(name)) || %{}
    adapter = Laravex.Filesystem.Resolver.module(cfg)
    adapter.ensure_supported!(name, cfg)
    root = adapter.root(cfg, name)
    %{name: name, root: root, cfg: cfg, adapter: adapter}
  end

  def put(path, contents, disk \\ nil, opts \\ []) do
    d = disk(disk)

    if s3_disk?(d), do: Laravex.Filesystem.Disks.S3.put(d, path, contents, opts)

    full = Path.join(d.root, path)
    File.mkdir_p!(Path.dirname(full))
    File.write!(full, contents)

    visibility =
      Keyword.get(opts, :visibility) ||
        Map.get(d.cfg, "visibility") ||
        Map.get(d.cfg, :visibility)

    apply_visibility(full, visibility)
    :ok
  end

  @doc "Append contents to a file, creating it if missing (Laravel `append`)."
  def append(path, contents, disk \\ nil) do
    d = disk(disk)
    full = Path.join(d.root, path)
    File.mkdir_p!(Path.dirname(full))
    File.write!(full, contents, [:append])
    :ok
  end

  @doc "Prepend contents to a file, creating it if missing (Laravel `prepend`)."
  def prepend(path, contents, disk \\ nil) do
    d = disk(disk)
    full = Path.join(d.root, path)
    File.mkdir_p!(Path.dirname(full))
    existing = if File.exists?(full), do: File.read!(full), else: ""
    File.write!(full, to_string(contents) <> existing)
    :ok
  end

  def get(path, disk \\ nil) do
    d = disk(disk)

    if s3_disk?(d) do
      Laravex.Filesystem.Disks.S3.get(d, path)
    else
      File.read!(Path.join(d.root, path))
    end
  end

  def exists?(path, disk \\ nil) do
    d = disk(disk)

    if s3_disk?(d) do
      Laravex.Filesystem.Disks.S3.exists?(d, path)
    else
      File.exists?(Path.join(d.root, path))
    end
  end

  def missing?(path, disk \\ nil), do: not exists?(path, disk)

  def delete(path, disk \\ nil) do
    d = disk(disk)

    if s3_disk?(d) do
      Laravex.Filesystem.Disks.S3.delete(d, path)
    else
      _ = File.rm(Path.join(d.root, path))
      :ok
    end
  end

  def size(path, disk \\ nil) do
    d = disk(disk)

    case File.stat(Path.join(d.root, path)) do
      {:ok, %{size: size}} -> size
      _ -> 0
    end
  end

  @doc "Last modification unix timestamp, or nil if missing (Laravel `lastModified`)."
  def last_modified(path, disk \\ nil) do
    d = disk(disk)

    case File.stat(Path.join(d.root, path), time: :posix) do
      {:ok, %{mtime: n}} when is_integer(n) -> n
      _ -> nil
    end
  end

  def copy(from, to, disk \\ nil) do
    d = disk(disk)
    src = Path.join(d.root, from)
    dest = Path.join(d.root, to)
    File.mkdir_p!(Path.dirname(dest))
    File.cp!(src, dest)
    :ok
  end

  def move(from, to, disk \\ nil) do
    d = disk(disk)
    src = Path.join(d.root, from)
    dest = Path.join(d.root, to)
    File.mkdir_p!(Path.dirname(dest))

    case File.rename(src, dest) do
      :ok -> :ok
      {:error, reason} -> raise File.Error, reason: reason, action: "rename", path: src
    end
  end

  @doc """
  Copy a file to another disk (Laravel `copyToDisk`).

  `options` may be a visibility string (`\"public\"` / `\"private\"`) or a keyword/
  map of put options (e.g. `visibility: \"public\"`).
  """
  def copy_to_disk(dest_disk, from, to \\ nil, options \\ []) do
    source = disk()
    destination = disk(dest_disk)
    target = to || from
    opts = normalize_put_options(options)
    contents = get(from, source.name)
    put(target, contents, destination.name, opts)
    true
  end

  @doc "Move a file to another disk (Laravel `moveToDisk`). Accepts the same options as `copy_to_disk/4`."
  def move_to_disk(dest_disk, from, to \\ nil, options \\ []) do
    if copy_to_disk(dest_disk, from, to, options) do
      delete(from)
      true
    else
      false
    end
  end

  defp normalize_put_options(options) when is_binary(options), do: [visibility: options]
  defp normalize_put_options(options) when is_atom(options), do: [visibility: to_string(options)]
  defp normalize_put_options(options) when is_list(options), do: options

  defp normalize_put_options(options) when is_map(options) do
    Enum.map(options, fn {k, v} -> {String.to_existing_atom(to_string(k)), v} end)
  rescue
    ArgumentError ->
      Enum.map(options, fn {k, v} -> {String.to_atom(to_string(k)), v} end)
  end

  defp normalize_put_options(_), do: []

  def files(directory, disk \\ nil) do
    d = disk(disk)
    dir = Path.join(d.root, directory)

    case File.ls(dir) do
      {:ok, entries} ->
        entries
        |> Enum.filter(fn name -> File.regular?(Path.join(dir, name)) end)
        |> Enum.map(fn name -> Path.join(directory, name) |> String.trim_leading("/") end)

      _ ->
        []
    end
  end

  @doc "List immediate subdirectories (Laravel `directories`)."
  def directories(directory, disk \\ nil) do
    d = disk(disk)
    dir = Path.join(d.root, directory)

    case File.ls(dir) do
      {:ok, entries} ->
        entries
        |> Enum.filter(fn name -> File.dir?(Path.join(dir, name)) end)
        |> Enum.map(fn name -> Path.join(directory, name) |> String.trim_leading("/") end)

      _ ->
        []
    end
  end

  @doc "Create a directory (Laravel `makeDirectory`)."
  def make_directory(directory, disk \\ nil) do
    d = disk(disk)
    File.mkdir_p!(Path.join(d.root, directory))
    :ok
  end

  @doc "Guess MIME type from path extension (Laravel `mimeType`)."
  def mime_type(path, disk \\ nil) do
    _ = disk(disk)

    case Path.extname(path) |> String.downcase() do
      ".html" -> "text/html"
      ".htm" -> "text/html"
      ".css" -> "text/css"
      ".js" -> "application/javascript"
      ".json" -> "application/json"
      ".xml" -> "application/xml"
      ".txt" -> "text/plain"
      ".csv" -> "text/csv"
      ".pdf" -> "application/pdf"
      ".png" -> "image/png"
      ".jpg" -> "image/jpeg"
      ".jpeg" -> "image/jpeg"
      ".gif" -> "image/gif"
      ".webp" -> "image/webp"
      ".svg" -> "image/svg+xml"
      ".ico" -> "image/x-icon"
      ".zip" -> "application/zip"
      ".gz" -> "application/gzip"
      ".mp3" -> "audio/mpeg"
      ".mp4" -> "video/mp4"
      ".wav" -> "audio/wav"
      ".woff" -> "font/woff"
      ".woff2" -> "font/woff2"
      ".ttf" -> "font/ttf"
      ".otf" -> "font/otf"
      _ -> "application/octet-stream"
    end
  end

  @doc "Recursively list files under a directory (Laravel `allFiles`)."
  def all_files(directory, disk \\ nil) do
    d = disk(disk)
    abs = Path.join(d.root, directory)
    collect_files(abs, directory)
  end

  @doc "Recursively list directories (Laravel `allDirectories`)."
  def all_directories(directory, disk \\ nil) do
    d = disk(disk)
    abs = Path.join(d.root, directory)
    collect_directories(abs, directory)
  end

  defp collect_files(abs, relative) do
    case File.ls(abs) do
      {:ok, entries} ->
        Enum.flat_map(entries, fn name ->
          full = Path.join(abs, name)
          rel = Path.join(relative, name) |> String.trim_leading("/")

          cond do
            File.regular?(full) -> [rel]
            File.dir?(full) -> collect_files(full, rel)
            true -> []
          end
        end)

      _ ->
        []
    end
  end

  defp collect_directories(abs, relative) do
    case File.ls(abs) do
      {:ok, entries} ->
        Enum.flat_map(entries, fn name ->
          full = Path.join(abs, name)
          rel = Path.join(relative, name) |> String.trim_leading("/")

          if File.dir?(full) do
            [rel | collect_directories(full, rel)]
          else
            []
          end
        end)

      _ ->
        []
    end
  end

  def delete_directory(directory, disk \\ nil) do
    d = disk(disk)
    _ = File.rm_rf(Path.join(d.root, directory))
    :ok
  end

  @doc "Store an uploaded file; returns the relative path on the disk."
  def store(%Laravex.Http.UploadedFile{} = file, directory \\ "", disk_name \\ "public") do
    ext =
      case Laravex.Http.UploadedFile.extension(file) do
        "" -> ""
        e -> "." <> e
      end

    name = Laravex.Support.Helpers.str_random(40) <> ext
    relative = Path.join([directory, name]) |> String.trim_leading("/")
    put(relative, file.contents || "", disk_name)
    relative
  end

  def put_file(directory, %Laravex.Http.UploadedFile{} = file, disk_name \\ "public") do
    store(file, directory, disk_name)
  end

  @doc "Store an uploaded file under a given name (Laravel `putFileAs`)."
  def put_file_as(directory, %Laravex.Http.UploadedFile{} = file, name, disk_name \\ "public")
      when is_binary(name) do
    ext =
      case Laravex.Http.UploadedFile.extension(file) do
        "" -> ""
        e -> "." <> e
      end

    basename =
      if Path.extname(name) == "" and ext != "", do: name <> ext, else: name

    relative = Path.join([directory, basename]) |> String.trim_leading("/")
    put(relative, file.contents || "", disk_name)
    relative
  end

  def url(path, disk_name \\ "public") do
    d = disk(disk_name)

    if s3_disk?(d) do
      Laravex.Filesystem.Disks.S3.url(path, d.cfg)
    else
      base = Map.get(d.cfg, "url") || Map.get(d.cfg, :url)

      cond do
        is_binary(base) and base != "" ->
          String.trim_trailing(base, "/") <> "/" <> String.trim_leading(path, "/")

        true ->
          "/storage/" <> String.trim_leading(path, "/")
      end
    end
  end

  @doc """
  Temporary signed URL for a stored path (Laravel `Storage::temporaryUrl`).

  `expiration` may be seconds from now, a unix timestamp, or a `DateTime`.
  """
  def temporary_url(path, expiration, opts \\ []) do
    disk_name = Keyword.get(opts, :disk, "public")
    absolute = url(path, disk_name)
    uri = URI.parse(absolute)
    signed_path = uri.path || absolute

    seconds =
      case expiration do
        %DateTime{} = dt ->
          max(DateTime.to_unix(dt) - System.system_time(:second), 0)

        n when is_integer(n) and n > 1_000_000_000 ->
          max(n - System.system_time(:second), 0)

        n when is_integer(n) ->
          n
      end

    signed = Laravex.Http.UrlSigner.temporary(signed_path, seconds)

    case uri do
      %URI{scheme: scheme, host: host} when is_binary(scheme) and is_binary(host) ->
        port =
          cond do
            is_nil(uri.port) -> ""
            scheme == "http" and uri.port == 80 -> ""
            scheme == "https" and uri.port == 443 -> ""
            true -> ":#{uri.port}"
          end

        "#{scheme}://#{host}#{port}#{signed}"

      _ ->
        signed
    end
  end

  def path(path, disk_name \\ nil) do
    d = disk(disk_name)
    Path.join(d.root, path)
  end

  def download(path, opts \\ []) do
    disk_name = Keyword.get(opts, :disk)
    filename = Keyword.get(opts, :as) || Path.basename(path)
    contents = get(path, disk_name)
    Laravex.Http.Response.download(contents, filename, opts)
  end

  @doc "Stream a stored file via HTTP without loading it entirely (Laravel `streamDownload`)."
  def stream_download(path, name \\ nil, disk \\ nil) do
    d = disk(disk)
    full = Path.join(d.root, path)
    filename = name || Path.basename(path)

    opts = [
      content_type: mime_type(path, disk),
      disk: disk
    ]

    Laravex.Http.Response.stream_download(full, filename, opts)
  end

  @doc "HTTP response for a stored file, inline by default (Laravel `Storage::response`)."
  def response(path, opts \\ []) do
    opts =
      opts
      |> Keyword.put_new(:inline, true)
      |> Keyword.put_new(:content_type, mime_type(path, Keyword.get(opts, :disk)))

    download(path, opts)
  end

  def link do
    links = Laravex.Config.Repository.get("filesystems.links", %{})

    Enum.each(links, fn {link, target} ->
      File.mkdir_p!(Path.dirname(link))
      _ = if File.exists?(link), do: File.rm_rf!(link)
      File.ln_s!(target, link)
    end)

    :ok
  end

  @doc "Set file visibility (Laravel `setVisibility`). Local: public=0644, private=0600."
  def set_visibility(path, visibility, disk \\ nil) do
    d = disk(disk)
    apply_visibility(Path.join(d.root, path), visibility)
  end

  @doc "Get file visibility as `\"public\"` or `\"private\"` (Laravel `getVisibility`)."
  def get_visibility(path, disk \\ nil) do
    d = disk(disk)

    case File.stat(Path.join(d.root, path)) do
      {:ok, %{mode: mode}} ->
        perms = Bitwise.band(mode, 0o777)
        if Bitwise.band(perms, 0o004) != 0, do: "public", else: "private"

      _ ->
        nil
    end
  end

  defp apply_visibility(_full, nil), do: :ok

  defp apply_visibility(full, "public") do
    _ = File.chmod(full, 0o644)
    :ok
  rescue
    _ -> :ok
  end

  defp apply_visibility(full, :public), do: apply_visibility(full, "public")

  defp apply_visibility(full, "private") do
    # Best-effort local permission bit (ignored on some platforms / sandboxes)
    _ = File.chmod(full, 0o600)
    :ok
  rescue
    _ -> :ok
  end

  defp apply_visibility(full, :private), do: apply_visibility(full, "private")
  defp apply_visibility(_, _), do: :ok

  defp s3_disk?(%{adapter: Laravex.Filesystem.Disks.S3}), do: true
  defp s3_disk?(_), do: false
end

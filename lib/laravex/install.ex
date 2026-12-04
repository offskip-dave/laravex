defmodule Laravex.Install do
  @moduledoc "install:* commands for optional Laravel-like features."

  alias Laravex.Console.Output
  alias Laravex.Console.Prompts

  def api do
    base = Laravex.Foundation.Application.base_path()

    File.write!(Path.join(base, "routes/api.ex"), """
    defmodule Routes.Api do
      alias Laravex.Routing.Router

      def register do
        Router.group([prefix: "api", middleware: ["api"]], fn ->
          Router.get("/user", fn request ->
            user =
              case Laravex.Http.Request.bearer_token(request) do
                nil -> nil
                token -> Laravex.Auth.Token.find_user(token)
              end

            if user do
              Laravex.Http.Response.json(%{id: user.id, email: user.email, name: user.name})
            else
              Laravex.Http.Response.json(%{message: "Unauthenticated."}, 401)
            end
          end)
        end)
      end
    end
    """)

    Output.info("API scaffolding installed successfully.")
    Output.comment("Routes.Api auto-registers on boot. Run: mix compile && ./artisan migrate")
    :ok
  end

  def broadcasting do
    base = Laravex.Foundation.Application.base_path()

    File.write!(Path.join(base, "routes/channels.ex"), """
    defmodule Routes.Channels do
      @moduledoc "Broadcast channel authorization (Laravel routes/channels.php)."

      def register do
        Laravex.Broadcasting.Channel.channel("App.Models.User.{id}", fn user, %{"id" => id} ->
          not is_nil(user) and to_string(user.id) == to_string(id)
        end)

        :ok
      end
    end
    """)

    File.write!(Path.join(base, "config/broadcasting.exs"), """
    %{
      "default" => Laravex.Env.get("BROADCAST_CONNECTION", "log"),
      "connections" => %{
        "log" => %{"driver" => "log"},
        "null" => %{"driver" => "null"},
        "reverb" => %{"driver" => "reverb"},
        "pusher" => %{"driver" => "pusher"},
        "ably" => %{"driver" => "ably"}
      }
    }
    """)

    Output.info("Broadcasting scaffolding installed successfully.")
    :ok
  end

  @doc """
  Install Inertia SPA stack.

  Flags: `--react`, `--vue`, `--svelte`. With no flag and a TTY, prompts via Prompts.select.
  """
  def inertia(args \\ []) do
    stack = resolve_stack(args, default: nil, prompt?: true)

    if is_nil(stack) do
      Output.error("Choose a stack: --react, --vue, or --svelte")
      {:error, :stack_required}
    else
      install_inertia_stack(stack)
    end
  end

  @doc """
  Install auth starter kit.

  Flags: `--react|--vue|--svelte|--blade`. Default (TTY) prompts; prefer React.
  Non-blade paths call `install:inertia` then scaffold Inertia auth pages.
  """
  def starter_kit(args \\ []) do
    stack = resolve_stack(args, default: "react", prompt?: true, include_blade: true)

    case stack do
      "blade" ->
        install_blade_starter()

      stack when stack in ["react", "vue", "svelte"] ->
        install_inertia_stack(stack)
        install_inertia_auth(stack)

      _ ->
        install_inertia_stack("react")
        install_inertia_auth("react")
    end
  end

  defp resolve_stack(args, opts) do
    include_blade = Keyword.get(opts, :include_blade, false)
    prompt? = Keyword.get(opts, :prompt?, true)
    default = Keyword.get(opts, :default)

    cond do
      Enum.any?(args, &(&1 in ["--react", "react"])) ->
        "react"

      Enum.any?(args, &(&1 in ["--vue", "vue"])) ->
        "vue"

      Enum.any?(args, &(&1 in ["--svelte", "svelte"])) ->
        "svelte"

      include_blade and Enum.any?(args, &(&1 in ["--blade", "blade"])) ->
        "blade"

      prompt? and tty?() ->
        options =
          if include_blade,
            do: ["react", "vue", "svelte", "blade"],
            else: ["react", "vue", "svelte"]

        label =
          if include_blade,
            do: "Which starter stack?",
            else: "Which Inertia stack?"

        choice = Prompts.select(label, options)
        choice || default || List.first(options)

      true ->
        default
    end
  end

  defp tty? do
    case :io.getopts(:standard_io) do
      opts when is_list(opts) ->
        Keyword.get(opts, :binary, false) != false and :io.columns() != {:error, :enotsup}

      _ ->
        false
    end
  rescue
    _ -> false
  end

  defp install_inertia_stack(stack) when stack in ["react", "vue", "svelte"] do
    base = Laravex.Foundation.Application.base_path()
    File.mkdir_p!(Path.join(base, "config"))
    File.mkdir_p!(Path.join([base, "resources", "js", "Pages"]))
    File.mkdir_p!(Path.join([base, "resources", "js", "Layouts"]))
    File.mkdir_p!(Path.join([base, "resources", "css"]))
    File.mkdir_p!(Path.join([base, "resources", "views"]))

    File.write!(Path.join(base, "config/inertia.exs"), """
    %{
      "version" => nil,
      "ssr" => false,
      "stack" => "#{stack}"
    }
    """)

    write_package_json(base, stack)
    write_vite_config(base, stack)
    write_css(base)
    write_js_entry(base, stack)
    write_welcome_page(base, stack)
    write_layout(base, stack)
    write_root_blade(base)
    replace_home_route(base)

    Output.info("Inertia (#{stack}) scaffolding installed successfully.")
    Output.comment("Next: install JS deps (npm/pnpm/yarn) then npm run dev")
    Output.comment("Root shell: resources/views/app.blade.php — pages under resources/js/Pages")
    :ok
  end

  defp write_package_json(base, stack) do
    {framework_deps, entry} =
      case stack do
        "react" ->
          {"""
             "@inertiajs/react": "^2.0.0",
             "react": "^18.3.1",
             "react-dom": "^18.3.1",
             "@vitejs/plugin-react": "^4.3.4",
           """, "resources/js/app.tsx"}

        "vue" ->
          {"""
             "@inertiajs/vue3": "^2.0.0",
             "vue": "^3.5.13",
             "@vitejs/plugin-vue": "^5.2.1",
           """, "resources/js/app.js"}

        "svelte" ->
          {"""
             "@inertiajs/svelte": "^2.0.0",
             "svelte": "^5.16.0",
             "@sveltejs/vite-plugin-svelte": "^5.0.3",
           """, "resources/js/app.js"}
      end

    File.write!(Path.join(base, "package.json"), """
    {
      "private": true,
      "type": "module",
      "scripts": {
        "dev": "vite",
        "build": "vite build"
      },
      "devDependencies": {
        "axios": "^1.7.9",
        "laravel-vite-plugin": "^1.1.1",
        "vite": "^6.0.0",
    #{String.trim_trailing(framework_deps)}
      }
    }
    """)

    # Keep a marker comment in a small README for agents (optional skip)
    _ = entry
    :ok
  end

  defp write_vite_config(base, stack) do
    {plugin_import, plugin_use, input} =
      case stack do
        "react" ->
          {"import react from '@vitejs/plugin-react';", "react(),",
           "['resources/css/app.css', 'resources/js/app.tsx']"}

        "vue" ->
          {"import vue from '@vitejs/plugin-vue';", "vue(),",
           "['resources/css/app.css', 'resources/js/app.js']"}

        "svelte" ->
          {"import { svelte } from '@sveltejs/vite-plugin-svelte';", "svelte(),",
           "['resources/css/app.css', 'resources/js/app.js']"}
      end

    File.write!(Path.join(base, "vite.config.js"), """
    import { defineConfig } from 'vite';
    import laravel from 'laravel-vite-plugin';
    #{plugin_import}

    export default defineConfig({
      plugins: [
        laravel({
          input: #{input},
          refresh: true,
        }),
        #{plugin_use}
      ],
      server: {
        watch: {
          usePolling: true,
        },
      },
    });
    """)
  end

  defp write_css(base) do
    path = Path.join([base, "resources", "css", "app.css"])

    unless File.exists?(path) do
      File.write!(path, """
      /* Laravex app styles */
      body {
        font-family: ui-sans-serif, system-ui, sans-serif;
        margin: 0;
      }
      """)
    end
  end

  defp write_js_entry(base, "react") do
    File.write!(Path.join([base, "resources", "js", "app.tsx"]), """
    // laravex-inertia
    import '../css/app.css';
    import { createInertiaApp } from '@inertiajs/react';
    import { createRoot } from 'react-dom/client';
    import { resolvePageComponent } from 'laravel-vite-plugin/inertia-helpers';

    createInertiaApp({
      title: (title) => (title ? `${title} — Laravex` : 'Laravex'),
      resolve: (name) =>
        resolvePageComponent(`./Pages/${name}.tsx`, import.meta.glob('./Pages/**/*.tsx')),
      setup({ el, App, props }) {
        createRoot(el).render(<App {...props} />);
      },
    });
    """)
  end

  defp write_js_entry(base, "vue") do
    File.write!(Path.join([base, "resources", "js", "app.js"]), """
    // laravex-inertia
    import '../css/app.css';
    import { createApp, h } from 'vue';
    import { createInertiaApp } from '@inertiajs/vue3';
    import { resolvePageComponent } from 'laravel-vite-plugin/inertia-helpers';

    createInertiaApp({
      title: (title) => (title ? `${title} — Laravex` : 'Laravex'),
      resolve: (name) =>
        resolvePageComponent(`./Pages/${name}.vue`, import.meta.glob('./Pages/**/*.vue')),
      setup({ el, App, props }) {
        createApp({ render: () => h(App, props) }).mount(el);
      },
    });
    """)
  end

  defp write_js_entry(base, "svelte") do
    File.write!(Path.join([base, "resources", "js", "app.js"]), """
    // laravex-inertia
    import '../css/app.css';
    import { createInertiaApp } from '@inertiajs/svelte';
    import { resolvePageComponent } from 'laravel-vite-plugin/inertia-helpers';

    createInertiaApp({
      resolve: (name) =>
        resolvePageComponent(`./Pages/${name}.svelte`, import.meta.glob('./Pages/**/*.svelte')),
      setup({ el, App, props }) {
        new App({ target: el, props });
      },
    });
    """)
  end

  defp write_welcome_page(base, "react") do
    File.write!(Path.join([base, "resources", "js", "Pages", "Welcome.tsx"]), """
    import AppLayout from '../Layouts/AppLayout';

    export default function Welcome({ appName, version }: { appName: string; version?: string }) {
      return (
        <AppLayout title="Welcome">
          <h1>{appName}</h1>
          <p>Inertia + React on Laravex{version ? ` (${version})` : ''}.</p>
        </AppLayout>
      );
    }
    """)
  end

  defp write_welcome_page(base, "vue") do
    File.write!(Path.join([base, "resources", "js", "Pages", "Welcome.vue"]), """
    <script setup>
    import AppLayout from '../Layouts/AppLayout.vue';
    defineProps({ appName: String, version: String });
    </script>

    <template>
      <AppLayout title="Welcome">
        <h1>{{ appName }}</h1>
        <p>Inertia + Vue on Laravex{{ version ? ` (${version})` : '' }}.</p>
      </AppLayout>
    </template>
    """)
  end

  defp write_welcome_page(base, "svelte") do
    File.write!(Path.join([base, "resources", "js", "Pages", "Welcome.svelte"]), """
    <script>
      import AppLayout from '../Layouts/AppLayout.svelte';
      export let appName;
      export let version = '';
    </script>

    <AppLayout title="Welcome">
      <h1>{appName}</h1>
      <p>Inertia + Svelte on Laravex{version ? ` (${version})` : ''}.</p>
    </AppLayout>
    """)
  end

  defp write_layout(base, "react") do
    File.write!(Path.join([base, "resources", "js", "Layouts", "AppLayout.tsx"]), """
    import { Head } from '@inertiajs/react';
    import { ReactNode } from 'react';

    export default function AppLayout({ title, children }: { title?: string; children: ReactNode }) {
      return (
        <>
          <Head title={title} />
          <main style={{ padding: '2rem' }}>{children}</main>
        </>
      );
    }
    """)
  end

  defp write_layout(base, "vue") do
    File.write!(Path.join([base, "resources", "js", "Layouts", "AppLayout.vue"]), """
    <script setup>
    import { Head } from '@inertiajs/vue3';
    defineProps({ title: String });
    </script>

    <template>
      <Head :title="title" />
      <main style="padding: 2rem">
        <slot />
      </main>
    </template>
    """)
  end

  defp write_layout(base, "svelte") do
    File.write!(Path.join([base, "resources", "js", "Layouts", "AppLayout.svelte"]), """
    <script>
      export let title = '';
    </script>

    <svelte:head>
      <title>{title}</title>
    </svelte:head>

    <main style="padding: 2rem">
      <slot />
    </main>
    """)
  end

  defp write_root_blade(base) do
    File.write!(Path.join([base, "resources", "views", "app.blade.php"]), """
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title inertia>Laravex</title>
        @vite(['resources/css/app.css', 'resources/js/app.tsx', 'resources/js/app.js'])
        @inertiaHead
      </head>
      <body>
        @inertia
      </body>
    </html>
    """)
  end

  defp replace_home_route(base) do
    contents = """
    defmodule Routes.Web do
      @moduledoc "Port of routes/web.php"

      alias Laravex.Routing.Router

      def register do
        Router.get("/", fn _request ->
          Laravex.Inertia.render("Welcome", %{
            "appName" => Laravex.Config.Repository.get("app.name", "Laravex"),
            "version" => Application.spec(:laravex, :vsn) |> to_string()
          })
        end)
      end
    end
    """

    File.write!(Path.join(base, "routes/web.ex"), contents)
  end

  defp install_inertia_auth(stack) do
    base = Laravex.Foundation.Application.base_path()
    write_inertia_auth_pages(base, stack)
    write_inertia_auth_controller(base)
    write_auth_routes(base)
    Output.info("Starter kit (Inertia #{stack}) installed successfully.")
    :ok
  end

  defp write_inertia_auth_pages(base, "react") do
    File.mkdir_p!(Path.join([base, "resources", "js", "Pages", "Auth"]))

    File.write!(Path.join([base, "resources", "js", "Pages", "Auth", "Login.tsx"]), """
    import { FormEvent } from 'react';
    import { useForm, Head } from '@inertiajs/react';

    export default function Login({ status }: { status?: string }) {
      const { data, setData, post, processing, errors } = useForm({
        email: '',
        password: '',
        remember: false,
      });

      function submit(e: FormEvent) {
        e.preventDefault();
        post('/login');
      }

      return (
        <>
          <Head title="Login" />
          <main style={{ padding: '2rem', maxWidth: 420 }}>
            <h1>Login</h1>
            {status && <p>{status}</p>}
            <form onSubmit={submit}>
              <label>
                Email
                <input value={data.email} onChange={(e) => setData('email', e.target.value)} type="email" />
              </label>
              {errors.email && <div>{errors.email}</div>}
              <label>
                Password
                <input value={data.password} onChange={(e) => setData('password', e.target.value)} type="password" />
              </label>
              <label>
                <input
                  type="checkbox"
                  checked={data.remember}
                  onChange={(e) => setData('remember', e.target.checked)}
                />{' '}
                Remember me
              </label>
              <button type="submit" disabled={processing}>Sign in</button>
            </form>
            <p><a href="/forgot-password">Forgot password?</a></p>
          </main>
        </>
      );
    }
    """)

    File.write!(Path.join([base, "resources", "js", "Pages", "Auth", "ForgotPassword.tsx"]), """
    import { FormEvent } from 'react';
    import { useForm, Head } from '@inertiajs/react';

    export default function ForgotPassword({ status }: { status?: string }) {
      const { data, setData, post, processing, errors } = useForm({ email: '' });

      function submit(e: FormEvent) {
        e.preventDefault();
        post('/forgot-password');
      }

      return (
        <>
          <Head title="Forgot Password" />
          <main style={{ padding: '2rem', maxWidth: 420 }}>
            <h1>Forgot Password</h1>
            {status && <p>{status}</p>}
            <form onSubmit={submit}>
              <label>
                Email
                <input value={data.email} onChange={(e) => setData('email', e.target.value)} type="email" />
              </label>
              {errors.email && <div>{errors.email}</div>}
              <button type="submit" disabled={processing}>Email Password Reset Link</button>
            </form>
          </main>
        </>
      );
    }
    """)

    File.write!(Path.join([base, "resources", "js", "Pages", "Auth", "ResetPassword.tsx"]), """
    import { FormEvent } from 'react';
    import { useForm, Head } from '@inertiajs/react';

    export default function ResetPassword({ token, email }: { token: string; email: string }) {
      const { data, setData, post, processing, errors } = useForm({
        token,
        email: email || '',
        password: '',
        password_confirmation: '',
      });

      function submit(e: FormEvent) {
        e.preventDefault();
        post('/reset-password');
      }

      return (
        <>
          <Head title="Reset Password" />
          <main style={{ padding: '2rem', maxWidth: 420 }}>
            <h1>Reset Password</h1>
            <form onSubmit={submit}>
              <label>
                Email
                <input value={data.email} onChange={(e) => setData('email', e.target.value)} type="email" />
              </label>
              {errors.email && <div>{errors.email}</div>}
              <label>
                Password
                <input value={data.password} onChange={(e) => setData('password', e.target.value)} type="password" />
              </label>
              {errors.password && <div>{errors.password}</div>}
              <label>
                Confirm
                <input
                  value={data.password_confirmation}
                  onChange={(e) => setData('password_confirmation', e.target.value)}
                  type="password"
                />
              </label>
              <button type="submit" disabled={processing}>Reset Password</button>
            </form>
          </main>
        </>
      );
    }
    """)
  end

  defp write_inertia_auth_pages(base, "vue") do
    File.mkdir_p!(Path.join([base, "resources", "js", "Pages", "Auth"]))

    File.write!(Path.join([base, "resources", "js", "Pages", "Auth", "Login.vue"]), """
    <script setup>
    import { useForm, Head } from '@inertiajs/vue3';
    defineProps({ status: String });
    const form = useForm({ email: '', password: '', remember: false });
    function submit() { form.post('/login'); }
    </script>
    <template>
      <Head title="Login" />
      <main style="padding: 2rem; max-width: 420px">
        <h1>Login</h1>
        <p v-if="status">{{ status }}</p>
        <form @submit.prevent="submit">
          <label>Email <input v-model="form.email" type="email" /></label>
          <div v-if="form.errors.email">{{ form.errors.email }}</div>
          <label>Password <input v-model="form.password" type="password" /></label>
          <label><input v-model="form.remember" type="checkbox" /> Remember me</label>
          <button type="submit" :disabled="form.processing">Sign in</button>
        </form>
        <p><a href="/forgot-password">Forgot password?</a></p>
      </main>
    </template>
    """)

    File.write!(Path.join([base, "resources", "js", "Pages", "Auth", "ForgotPassword.vue"]), """
    <script setup>
    import { useForm, Head } from '@inertiajs/vue3';
    defineProps({ status: String });
    const form = useForm({ email: '' });
    function submit() { form.post('/forgot-password'); }
    </script>
    <template>
      <Head title="Forgot Password" />
      <main style="padding: 2rem; max-width: 420px">
        <h1>Forgot Password</h1>
        <p v-if="status">{{ status }}</p>
        <form @submit.prevent="submit">
          <label>Email <input v-model="form.email" type="email" /></label>
          <div v-if="form.errors.email">{{ form.errors.email }}</div>
          <button type="submit" :disabled="form.processing">Email Password Reset Link</button>
        </form>
      </main>
    </template>
    """)

    File.write!(Path.join([base, "resources", "js", "Pages", "Auth", "ResetPassword.vue"]), """
    <script setup>
    import { useForm, Head } from '@inertiajs/vue3';
    const props = defineProps({ token: String, email: String });
    const form = useForm({
      token: props.token,
      email: props.email || '',
      password: '',
      password_confirmation: '',
    });
    function submit() { form.post('/reset-password'); }
    </script>
    <template>
      <Head title="Reset Password" />
      <main style="padding: 2rem; max-width: 420px">
        <h1>Reset Password</h1>
        <form @submit.prevent="submit">
          <label>Email <input v-model="form.email" type="email" /></label>
          <div v-if="form.errors.email">{{ form.errors.email }}</div>
          <label>Password <input v-model="form.password" type="password" /></label>
          <div v-if="form.errors.password">{{ form.errors.password }}</div>
          <label>Confirm <input v-model="form.password_confirmation" type="password" /></label>
          <button type="submit" :disabled="form.processing">Reset Password</button>
        </form>
      </main>
    </template>
    """)
  end

  defp write_inertia_auth_pages(base, "svelte") do
    File.mkdir_p!(Path.join([base, "resources", "js", "Pages", "Auth"]))

    File.write!(Path.join([base, "resources", "js", "Pages", "Auth", "Login.svelte"]), """
    <script>
      import { useForm } from '@inertiajs/svelte';
      export let status = '';
      const form = useForm({ email: '', password: '', remember: false });
      function submit() { $form.post('/login'); }
    </script>
    <svelte:head><title>Login</title></svelte:head>
    <main style="padding: 2rem; max-width: 420px">
      <h1>Login</h1>
      {#if status}<p>{status}</p>{/if}
      <form on:submit|preventDefault={submit}>
        <label>Email <input bind:value={$form.email} type="email" /></label>
        {#if $form.errors.email}<div>{$form.errors.email}</div>{/if}
        <label>Password <input bind:value={$form.password} type="password" /></label>
        <label><input type="checkbox" bind:checked={$form.remember} /> Remember me</label>
        <button type="submit" disabled={$form.processing}>Sign in</button>
      </form>
      <p><a href="/forgot-password">Forgot password?</a></p>
    </main>
    """)

    File.write!(
      Path.join([base, "resources", "js", "Pages", "Auth", "ForgotPassword.svelte"]),
      """
      <script>
        import { useForm } from '@inertiajs/svelte';
        export let status = '';
        const form = useForm({ email: '' });
        function submit() { $form.post('/forgot-password'); }
      </script>
      <svelte:head><title>Forgot Password</title></svelte:head>
      <main style="padding: 2rem; max-width: 420px">
        <h1>Forgot Password</h1>
        {#if status}<p>{status}</p>{/if}
        <form on:submit|preventDefault={submit}>
          <label>Email <input bind:value={$form.email} type="email" /></label>
          {#if $form.errors.email}<div>{$form.errors.email}</div>{/if}
          <button type="submit" disabled={$form.processing}>Email Password Reset Link</button>
        </form>
      </main>
      """
    )

    File.write!(Path.join([base, "resources", "js", "Pages", "Auth", "ResetPassword.svelte"]), """
    <script>
      import { useForm } from '@inertiajs/svelte';
      export let token;
      export let email = '';
      const form = useForm({ token, email, password: '', password_confirmation: '' });
      function submit() { $form.post('/reset-password'); }
    </script>
    <svelte:head><title>Reset Password</title></svelte:head>
    <main style="padding: 2rem; max-width: 420px">
      <h1>Reset Password</h1>
      <form on:submit|preventDefault={submit}>
        <label>Email <input bind:value={$form.email} type="email" /></label>
        {#if $form.errors.email}<div>{$form.errors.email}</div>{/if}
        <label>Password <input bind:value={$form.password} type="password" /></label>
        {#if $form.errors.password}<div>{$form.errors.password}</div>{/if}
        <label>Confirm <input bind:value={$form.password_confirmation} type="password" /></label>
        <button type="submit" disabled={$form.processing}>Reset Password</button>
      </form>
    </main>
    """)
  end

  defp write_inertia_auth_controller(base) do
    File.mkdir_p!(Path.join([base, "app", "Http", "Controllers"]))

    File.write!(Path.join(base, "app/Http/Controllers/auth_controller.ex"), """
    defmodule App.Http.Controllers.AuthController do
      def show_login(request) do
        status = Map.get(request.flash || %{}, "status")
        Laravex.Inertia.render("Auth/Login", %{"status" => status})
      end

      def login(request) do
        case Laravex.Auth.Guard.attempt(
               %{
                 "email" => Laravex.Http.Request.input(request, "email"),
                 "password" => Laravex.Http.Request.input(request, "password"),
                 "remember" => Laravex.Http.Request.input(request, "remember")
               },
               request
             ) do
          {:ok, _user, request} ->
            Process.put(:laravex_request, request)
            Laravex.Support.Helpers.redirect_with("/", %{"status" => "Welcome back!"})

          {:error, _} ->
            Laravex.Validation.flash_errors(request, %{"email" => ["These credentials do not match our records."]})
            |> then(fn req -> Process.put(:laravex_request, req); req end)
            raise Laravex.Validation.Failed,
              errors: %{"email" => ["These credentials do not match our records."]},
              request: Process.get(:laravex_request)
        end
      end

      def logout(request) do
        request = Laravex.Auth.Guard.logout(request)
        Process.put(:laravex_request, request)
        Laravex.Http.Response.redirect("/")
      end

      def show_forgot(request) do
        status = Map.get(request.flash || %{}, "status")
        Laravex.Inertia.render("Auth/ForgotPassword", %{"status" => status})
      end

      def send_reset(request) do
        email = Laravex.Http.Request.input(request, "email")
        Laravex.Validation.validate_request(request, %{"email" => "required|email"})

        case Laravex.Auth.Password.send_reset_link(%{"email" => email}) do
          :sent ->
            Laravex.Support.Helpers.redirect_with("/login", %{
              "status" => "We have emailed your password reset link."
            })

          :throttled ->
            Laravex.Support.Helpers.redirect_with("/forgot-password", %{
              "status" => "Please wait before retrying."
            })

          :user ->
            Laravex.Support.Helpers.redirect_with("/login", %{
              "status" => "We have emailed your password reset link."
            })
        end
      end

      def show_reset(request) do
        token = request.route_params["token"]
        email = Laravex.Http.Request.input(request, "email") || ""
        Laravex.Inertia.render("Auth/ResetPassword", %{"token" => token, "email" => email})
      end

      def reset(request) do
        Laravex.Validation.validate_request(request, %{
          "token" => "required",
          "email" => "required|email",
          "password" => "required|confirmed|min:8"
        })

        case Laravex.Auth.Password.reset(%{
               "email" => Laravex.Http.Request.input(request, "email"),
               "token" => Laravex.Http.Request.input(request, "token"),
               "password" => Laravex.Http.Request.input(request, "password")
             }) do
          :reset ->
            Laravex.Support.Helpers.redirect_with("/login", %{"status" => "Your password has been reset."})

          _ ->
            Laravex.Support.Helpers.redirect_with("/forgot-password", %{
              "status" => "This password reset token is invalid."
            })
        end
      end
    end
    """)
  end

  defp write_auth_routes(base) do
    File.write!(Path.join(base, "routes/auth.ex"), """
    defmodule Routes.Auth do
      alias Laravex.Routing.Router

      def register do
        Router.get("/login", &App.Http.Controllers.AuthController.show_login/1, name: "login")
        Router.post("/login", &App.Http.Controllers.AuthController.login/1)
        Router.post("/logout", &App.Http.Controllers.AuthController.logout/1)
        Router.get("/forgot-password", &App.Http.Controllers.AuthController.show_forgot/1, name: "password.request")
        Router.post("/forgot-password", &App.Http.Controllers.AuthController.send_reset/1, name: "password.email")
        Router.get("/reset-password/{token}", &App.Http.Controllers.AuthController.show_reset/1, name: "password.reset")
        Router.post("/reset-password", &App.Http.Controllers.AuthController.reset/1, name: "password.update")
      end
    end
    """)
  end

  defp install_blade_starter do
    base = Laravex.Foundation.Application.base_path()
    File.mkdir_p!(Path.join(base, "resources/views/auth"))

    File.write!(Path.join(base, "resources/views/auth/login.blade.php"), """
    <!DOCTYPE html>
    <html><head><title>Login</title></head>
    <body>
      <h1>Login</h1>
      @session('status')
        <p>{{ value }}</p>
      @endsession
      <form method="POST" action="/login">
        @csrf
        <label>Email <input name="email" type="email" value="{{ old('email') }}"></label>
        @error('email')<div>{{ message }}</div>@enderror
        <label>Password <input name="password" type="password"></label>
        <label><input name="remember" type="checkbox" value="1"> Remember me</label>
        <button type="submit">Sign in</button>
      </form>
      <p><a href="/forgot-password">Forgot password?</a></p>
    </body></html>
    """)

    File.write!(Path.join(base, "resources/views/auth/forgot_password.blade.php"), """
    <!DOCTYPE html>
    <html><head><title>Forgot Password</title></head>
    <body>
      <h1>Forgot Password</h1>
      @session('status')
        <p>{{ value }}</p>
      @endsession
      <form method="POST" action="/forgot-password">
        @csrf
        <label>Email <input name="email" type="email" value="{{ old('email') }}"></label>
        @error('email')<div>{{ message }}</div>@enderror
        <button type="submit">Email Password Reset Link</button>
      </form>
    </body></html>
    """)

    File.write!(Path.join(base, "resources/views/auth/reset_password.blade.php"), """
    <!DOCTYPE html>
    <html><head><title>Reset Password</title></head>
    <body>
      <h1>Reset Password</h1>
      <form method="POST" action="/reset-password">
        @csrf
        <input type="hidden" name="token" value="{{ token }}">
        <label>Email <input name="email" type="email" value="{{ old('email', email) }}"></label>
        <label>Password <input name="password" type="password"></label>
        <label>Confirm <input name="password_confirmation" type="password"></label>
        @error('email')<div>{{ message }}</div>@enderror
        @error('password')<div>{{ message }}</div>@enderror
        <button type="submit">Reset Password</button>
      </form>
    </body></html>
    """)

    File.mkdir_p!(Path.join([base, "app", "Http", "Controllers"]))

    File.write!(Path.join(base, "app/Http/Controllers/auth_controller.ex"), """
    defmodule App.Http.Controllers.AuthController do
      def show_login(_request), do: Laravex.View.make("auth/login")

      def login(request) do
        case Laravex.Auth.Guard.attempt(
               %{
                 "email" => Laravex.Http.Request.input(request, "email"),
                 "password" => Laravex.Http.Request.input(request, "password"),
                 "remember" => Laravex.Http.Request.input(request, "remember")
               },
               request
             ) do
          {:ok, _user, request} ->
            Process.put(:laravex_request, request)
            Laravex.Support.Helpers.redirect_with("/", %{"status" => "Welcome back!"})

          {:error, _} ->
            Laravex.Validation.flash_errors(request, %{"email" => ["These credentials do not match our records."]})
            |> then(fn req -> Process.put(:laravex_request, req); req end)
            raise Laravex.Validation.Failed,
              errors: %{"email" => ["These credentials do not match our records."]},
              request: Process.get(:laravex_request)
        end
      end

      def logout(request) do
        request = Laravex.Auth.Guard.logout(request)
        Process.put(:laravex_request, request)
        Laravex.Http.Response.redirect("/")
      end

      def show_forgot(_request), do: Laravex.View.make("auth/forgot_password")

      def send_reset(request) do
        email = Laravex.Http.Request.input(request, "email")
        Laravex.Validation.validate_request(request, %{"email" => "required|email"})

        case Laravex.Auth.Password.send_reset_link(%{"email" => email}) do
          :sent ->
            Laravex.Support.Helpers.redirect_with("/login", %{
              "status" => "We have emailed your password reset link."
            })

          :throttled ->
            Laravex.Support.Helpers.redirect_with("/forgot-password", %{
              "status" => "Please wait before retrying."
            })

          :user ->
            Laravex.Support.Helpers.redirect_with("/login", %{
              "status" => "We have emailed your password reset link."
            })
        end
      end

      def show_reset(request) do
        token = request.route_params["token"]
        email = Laravex.Http.Request.input(request, "email") || ""
        Laravex.View.make("auth/reset_password", %{token: token, email: email})
      end

      def reset(request) do
        Laravex.Validation.validate_request(request, %{
          "token" => "required",
          "email" => "required|email",
          "password" => "required|confirmed|min:8"
        })

        case Laravex.Auth.Password.reset(%{
               "email" => Laravex.Http.Request.input(request, "email"),
               "token" => Laravex.Http.Request.input(request, "token"),
               "password" => Laravex.Http.Request.input(request, "password")
             }) do
          :reset ->
            Laravex.Support.Helpers.redirect_with("/login", %{"status" => "Your password has been reset."})

          _ ->
            Laravex.Support.Helpers.redirect_with("/forgot-password", %{
              "status" => "This password reset token is invalid."
            })
        end
      end
    end
    """)

    write_auth_routes(base)
    Output.info("Starter kit (Blade) installed successfully.")
    :ok
  end
end

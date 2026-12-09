defmodule Bling.WebhookPlug do
  @behaviour Plug
  import Plug.Conn

  @built_in ["stripe", "braintree", "square", "adyen"]

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{path_info: ["webhooks", "stripe"]} = conn, _opts) do
    dispatch(conn, Bling.Provider.for_provider(:stripe))
  end

  def call(%Plug.Conn{path_info: ["webhooks", "billing", provider_str]} = conn, _opts) do
    case resolve_provider_from_slug(provider_str) do
      {:ok, resolved} ->
        dispatch(conn, resolved)

      :error ->
        conn |> send_resp(404, "unknown provider") |> halt()
    end
  end

  def call(conn, _opts), do: conn

  defp dispatch(conn, {mod, creds}) do
    raw_body = conn.assigns[:raw_body] || ""

    case mod.handle_webhook(conn, raw_body, creds) do
      {:ok, _result} ->
        conn |> send_resp(200, "ok") |> halt()

      {:error, reason} ->
        conn |> send_resp(400, inspect(reason)) |> halt()
    end
  end

  defp resolve_provider_from_slug(slug) when slug in @built_in do
    {:ok, Bling.Provider.for_provider(String.to_existing_atom(slug))}
  end

  defp resolve_provider_from_slug(slug) do
    resolver = Application.get_env(:bling, :provider_resolver)

    if resolver && function_exported?(resolver, :resolve_slug, 1) do
      case resolver.resolve_slug(slug) do
        {:ok, key} -> {:ok, Bling.Provider.for_provider(key)}
        _ -> :error
      end
    else
      :error
    end
  end
end

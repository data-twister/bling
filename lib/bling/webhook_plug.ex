defmodule Bling.WebhookPlug do
  @behaviour Plug
  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{path_info: ["webhooks", "billing", provider_str]} = conn, _opts)
      when provider_str in ["stripe", "braintree", "square", "adyen"] do
    provider = String.to_existing_atom(provider_str)
    {mod, creds} = Bling.Provider.for_provider(provider)
    raw_body = conn.assigns[:raw_body] || ""

    case mod.handle_webhook(conn, raw_body, creds) do
      {:ok, _result} ->
        conn |> send_resp(200, "ok") |> halt()

      {:error, reason} ->
        conn |> send_resp(400, inspect(reason)) |> halt()
    end
  end

  def call(conn, _opts), do: conn
end

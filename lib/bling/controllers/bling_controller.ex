# lib/bling/controllers/bling_controller.ex
defmodule Bling.Controllers.BlingController do
  @moduledoc false

  use Phoenix.Controller,
    formats: [:html, :json],
    layouts: [html: Bling.Controllers.Layouts]

  plug(Bling.Plugs.AssignCustomer)

  def finalize(conn, _params) do
    props = get_props(conn)

    if props.payment_intent || props.setup_intent || props.provider != "stripe" do
      conn
      |> assign(:props, props)
      |> render(:finalize)
    else
      redirect(conn, to: "/")
    end
  end

  def setup_payment(conn, _params) do
    {mod, creds} = Bling.Provider.active(conn.assigns.customer)

    case mod.create_setup_token(conn.assigns.customer, creds) do
      {:ok, token_payload} ->
        json(conn, token_payload)

      {:error, reason} ->
        conn |> put_status(422) |> json(%{error: inspect(reason)})
    end
  end

  def store_payment_method(conn, params) do
    {mod, creds} = Bling.Provider.active(conn.assigns.customer)

    token =
      params["payment_method_id"] ||
        params["nonce"] ||
        params["payment_token"] ||
        params["source_id"]

    case mod.store_payment_method(conn.assigns.customer, token, params, creds) do
      {:ok, customer} ->
        conn = assign(conn, :customer, customer)
        json(conn, %{props: get_props(conn)})

      {:error, reason} ->
        conn |> put_status(422) |> json(%{error: inspect(reason)})
    end
  end

  defp get_props(conn) do
    router = conn.assigns.route_helpers
    customer_type = conn.params["customer_type"]
    customer_id = conn.params["customer_id"]
    finalize_url = router.bling_finalize_url(conn, :finalize, customer_type, customer_id)
    base_url = String.replace_trailing(finalize_url, "/finalize", "")

    {mod, creds} = Bling.Provider.active(conn.assigns.customer)
    provider_name = mod |> Module.split() |> List.last() |> String.downcase()

    intents =
      case mod.retrieve_intent(conn.assigns.customer, conn.params, creds) do
        {:ok, map} -> map
        _ -> %{payment_intent: nil, setup_intent: nil}
      end

    %{
      provider: provider_name,
      plan_id: conn.params["plan"],
      finalize_url: finalize_url,
      base_url: base_url,
      return_to: conn.params["return_to"] || "/settings/billing",
      payment_intent: intents[:payment_intent],
      setup_intent: intents[:setup_intent],
      payment_method: get_payment_method(conn.assigns.customer)
    }
  end

  defp get_payment_method(%{payment_id: nil}), do: nil

  defp get_payment_method(customer),
    do: Map.take(customer, [:payment_id, :payment_type, :payment_last_four])
end

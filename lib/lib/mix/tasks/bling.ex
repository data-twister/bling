defmodule Bling do
  @moduledoc """
  Retrieves config values and provides helper methods.
  """

  @type customer :: any
  @type conn :: Plug.Conn.t()
  @type event :: Stripe.Event.t()

  @callback can_manage_billing?(conn, customer) :: boolean
  @callback to_stripe_params(customer) :: map
  @callback tax_rate_ids(customer) :: [binary]
  @callback handle_stripe_webhook_event(event) :: any

  def bling do
    Application.get_env(:bling, :bling)
  end

  def repo do
    Application.get_env(:bling, :repo)
  end

  def customers do
    Application.get_env(:bling, :customers, [])
  end

  def subscription do
    Application.get_env(:bling, :subscription)
  end

  def subscription_item do
    Application.get_env(:bling, :subscription_item)
  end

  def plan do
    Application.get_env(:bling, :plan, Bling.Plan)
  end

  def format_subscription_items(prices) do
    Enum.map(prices, fn
      {price_id, nil} -> %{price: price_id}
      {price_id, quantity} -> %{price: price_id, quantity: quantity}
      price_id when is_binary(price_id) -> %{price: price_id}
    end)
  end

  def module_from_customer_type(type) do
    Enum.find_value(customers(), fn {name, mod} ->
      if to_string(name) == to_string(type), do: mod, else: nil
    end)
  end

  def customer_type_from_struct(customer) do
    Enum.find_value(customers(), fn {name, mod} ->
      if customer.__struct__ == mod, do: to_string(name), else: nil
    end)
  end

  def customer_from_stripe_id(stripe_id) do
    Enum.find_value(customers(), fn {_, schema} ->
      repo().get_by(schema, stripe_id: stripe_id)
    end)
  end

  def active_subscription(customer) do
    Bling.Subscriptions.active_subscription(customer)
  end

  def checkout_session(customer, tier, opts \\ []) do
    {mod, creds} = Bling.Provider.active(customer)
    mod.create_checkout_session(customer, tier, opts, creds)
  end

  def swap_subscription(customer, sub, tier) do
    {mod, creds} = Bling.Provider.for_provider(sub.provider)
    mod.swap_subscription(customer, sub.stripe_id, tier, creds)
  end

  def billing_portal_url(customer, return_url) do
    {mod, creds} = Bling.Provider.active(customer)
    mod.billing_portal_url(customer, return_url, creds)
  end

  def record_event(customer, event_name, quantity, opts \\ []) do
    provider =
      case active_subscription(customer) do
        %{provider: p} when is_binary(p) -> p
        _ -> elem(Bling.Provider.active(customer), 0)
      end

    {mod, creds} = Bling.Provider.for_provider(provider)
    mod.record_meter_event(customer, event_name, quantity, opts, creds)
  end
end

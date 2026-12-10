# lib/bling/meters.ex
defmodule Bling.Meters do
  @moduledoc """
  Routes metered usage events to Stripe Billing Meters (if pinned to `:stripe`)
  or to `Bling.UsageRecord` (for `:braintree` and `:square`).
  """

  def record_event(customer, event_name, value \\ 1, opts \\ []) do
    provider = resolve_provider(customer, opts)
    {mod, creds} = Bling.Provider.for_provider(provider)
    mod.record_meter_event(customer, event_name, value, opts, creds)
  end

  @doc """
  Cancels a previously reported meter event by its `identifier`.
  """
  def cancel_event(event_name, identifier, opts \\ []) do
    stripe_opts = Keyword.get(opts, :stripe, []) |> Keyword.new()

    Stripe.Billing.MeterEventAdjustment.create(
      %{
        event_name: event_name,
        type: "cancel",
        cancel: %{identifier: identifier}
      },
      stripe_opts
    )
  end

  @doc """
  Lists aggregated meter event summaries for a customer over a time window.
  """
  def list_summaries(meter_id, %{stripe_id: stripe_customer_id}, start_time, end_time, opts \\ [])
      when is_binary(stripe_customer_id) do
    stripe_opts = Keyword.get(opts, :stripe, []) |> Keyword.new()

    params =
      %{
        customer: stripe_customer_id,
        start_time: start_time,
        end_time: end_time
      }
      |> maybe_put(:value_grouping_window, Keyword.get(opts, :value_grouping_window))

    Stripe.Billing.MeterEventSummary.list(meter_id, params, stripe_opts)
  end

  defp resolve_provider(customer, opts) do
    cond do
      Keyword.has_key?(opts, :provider) ->
        Keyword.get(opts, :provider)

      Map.get(customer, :id) ->
        case Bling.Subscriptions.active_subscription(customer) do
          %{provider: p} when is_binary(p) and p != "" -> p
          _ -> Bling.Provider.active_key(customer)
        end

      true ->
        Bling.Provider.active_key(customer)
    end
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, val), do: Map.put(map, key, val)
end

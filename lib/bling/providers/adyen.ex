defmodule Bling.Providers.Adyen do
  @behaviour Bling.Provider
  import Ecto.Changeset

  @test_url "https://adyen.com"

  defp api_url(creds) do
    if to_string(creds[:environment] || creds["environment"]) == "production" do
      prefix = creds[:live_url_prefix] || creds["live_url_prefix"] || ""
      "https://#{prefix}adyenpayments.com"
    else
      @test_url
    end
  end

  defp headers(creds) do
    api_key = creds[:api_key] || creds["api_key"] || ""
    [{"x-api-key", api_key}, {"content-type", "application/json"}]
  end

  defp merchant_account(creds),
    do: creds[:merchant_account] || creds["merchant_account"] || ""

  @impl true
  def create_customer(customer, _creds) do
    # Adyen identifies customers by your own shopperReference
    {:ok, to_string(customer.id)}
  end

  @impl true
  def sync_plans(creds) do
    # Adyen does not host a SaaS plan catalog; seed plans from creds[:plans] if provided
    (creds[:plans] || creds["plans"] || [])
    |> Enum.each(fn plan ->
      Bling.Plans.upsert_plan(Map.put(plan, :provider, "adyen"))
    end)

    :ok
  end

  @impl true
  def create_checkout_session(customer, %{plan: plan}, opts, _creds) do
    type = Bling.customer_type_from_struct(customer)
    return_to = Keyword.get(opts, :success_url, "/settings/billing")
    query = URI.encode_query(%{plan: plan.stripe_price_id, return_to: return_to})

    {:ok, %{url: "/billing/#{type}/#{customer.id}/finalize?#{query}"}}
  end

  @impl true
  def swap_subscription(_customer, sub_id, %{plan: new_plan}, _creds) do
    repo = Bling.repo()

    if db_sub = repo.get_by(Bling.subscription(), stripe_id: sub_id) do
      db_sub =
        db_sub
        |> change(%{stripe_status: "active", ends_at: nil})
        |> repo.update!()
        |> repo.preload(:subscription_items)

      Enum.each(db_sub.subscription_items, fn item ->
        item
        |> change(%{
          stripe_product_id: new_plan.stripe_product_id,
          stripe_price_id: new_plan.stripe_price_id
        })
        |> repo.update!()
      end)

      {:ok, db_sub}
    else
      {:error, :subscription_not_found}
    end
  end

  @impl true
  def cancel_subscription(sub, _opts, _creds) do
    ends_at = sub.ends_at || (DateTime.utc_now() |> DateTime.truncate(:second))
    {:ok, %{ends_at: ends_at}}
  end

  @impl true
  def cancel_subscription_now(_sub, _opts, _creds) do
    {:ok, %{stripe_status: "canceled"}}
  end

  @impl true
  def resume_subscription(_sub, _opts, _creds) do
    {:ok, %{stripe_status: "active"}}
  end

  @impl true
  def record_meter_event(customer, event_name, quantity, opts, _creds) do
    Bling.UsageRecord.record(customer, :adyen, event_name, quantity, opts)
  end

  @impl true
  def billing_portal_url(customer, return_url, _creds) do
    type = Bling.customer_type_from_struct(customer)
    query = URI.encode_query(%{return_to: return_url})
    {:ok, "/billing/#{type}/#{customer.id}/finalize?#{query}"}
  end

  @impl true
  def create_setup_token(customer, creds) do
    shopper_ref = customer.stripe_id || to_string(customer.id)

    body = %{
      merchantAccount: merchant_account(creds),
      amount: %{value: 0, currency: "USD"},
      reference: "setup_#{shopper_ref}_#{System.os_time(:second)}",
      returnUrl: creds[:return_url] || creds["return_url"] || "https://localhost:4000/settings/billing",
      shopperReference: shopper_ref,
      recurringProcessingModel: "Subscription",
      storePaymentMethodMode: "enabled",
      shopperInteraction: "Ecommerce"
    }

    case Req.post("#{api_url(creds)}/sessions", json: body, headers: headers(creds)) do
      {:ok, %{status: status, body: %{"id" => id, "sessionData" => data}}}
      when status in [200, 201] ->
        client_key = creds[:client_key] || creds["client_key"] || creds[:public_key] || ""
        env = if to_string(creds[:environment] || creds["environment"]) == "production", do: "live", else: "test"
        {:ok, %{client_secret: Jason.encode!(%{id: id, sessionData: data, clientKey: client_key, environment: env})}}

      {:ok, %{body: err}} ->
        {:error, err}

      {:error, err} ->
        {:error, err}
    end
  end

  @impl true
  def retrieve_intent(customer, _params, creds) do
    case create_setup_token(customer, creds) do
      {:ok, %{client_secret: secret}} ->
        {:ok,
         %{
           payment_intent: nil,
           setup_intent: %{
             id: "adyen_setup_#{customer.id}",
             client_secret: secret,
             status: "requires_payment_method"
           }
         }}

      {:error, err} ->
        {:error, err}
    end
  end

  @impl true
  def store_payment_method(customer, payment_token, opts, creds) do
    repo = Bling.repo()
    shopper_ref = customer.stripe_id || to_string(customer.id)

    customer =
      if customer.stripe_id do
        customer
      else
        customer |> change(%{stripe_id: shopper_ref}) |> repo.update!()
      end

    # `payment_token` is either a storedPaymentMethodId or JSON state.data from Adyen Drop-in
    {recurring_id, last_four, brand} =
      case Jason.decode(payment_token) do
        {:ok, %{"paymentMethod" => pm} = state_data} ->
          charge_and_tokenize(shopper_ref, state_data, pm, creds)

        _ ->
          {payment_token, nil, "card"}
      end

    updated =
      customer
      |> change(%{
        payment_id: recurring_id,
        payment_type: brand || "card",
        payment_last_four: last_four
      })
      |> repo.update!()

    if plan_id = opts["plan"] do
      create_adyen_subscription(updated, recurring_id, plan_id, creds)
    end

    {:ok, updated}
  end

  defp charge_and_tokenize(shopper_ref, state_data, pm, creds) do
    body = %{
      merchantAccount: merchant_account(creds),
      amount: %{value: 0, currency: "USD"},
      reference: "tok_#{shopper_ref}_#{System.os_time(:second)}",
      paymentMethod: pm,
      browserInfo: state_data["browserInfo"],
      shopperReference: shopper_ref,
      recurringProcessingModel: "Subscription",
      storePaymentMethod: true,
      shopperInteraction: "Ecommerce"
    }

    case Req.post("#{api_url(creds)}/payments", json: body, headers: headers(creds)) do
      {:ok, %{status: 200, body: res}} ->
        additional = res["additionalData"] || %{}
        token = additional["recurring.recurringDetailReference"] || res["pspReference"]
        last4 = additional["cardSummary"]
        brand = additional["paymentMethod"] || "card"
        {token, last4, brand}

      _ ->
        {nil, nil, "card"}
    end
  end

  defp create_adyen_subscription(customer, recurring_id, plan_id, creds) do
    repo = Bling.repo()
    plan = repo.get_by(Bling.plan(), provider: "adyen", stripe_price_id: plan_id)
    amount = (plan && plan.unit_amount) || 0
    currency = String.upcase((plan && plan.currency) || "USD")

    if amount > 0 && recurring_id do
      charge_recurring(customer.stripe_id, recurring_id, amount, currency, "sub_init_#{plan_id}", creds)
    end

    sub_id = "adyen_sub_#{Ecto.UUID.generate()}"

    db_sub =
      customer
      |> Ecto.build_assoc(:subscriptions, %{
        name: "default",
        provider: "adyen",
        stripe_id: sub_id,
        stripe_status: "active"
      })
      |> repo.insert!()

    Ecto.build_assoc(db_sub, :subscription_items, %{
      stripe_id: "#{sub_id}_base",
      stripe_product_id: plan_id,
      stripe_price_id: plan_id,
      quantity: 1
    })
    |> repo.insert!()
  end

  defp charge_recurring(shopper_ref, recurring_id, amount_cents, currency, reference, creds) do
    body = %{
      merchantAccount: merchant_account(creds),
      amount: %{value: amount_cents, currency: currency},
      reference: reference,
      paymentMethod: %{storedPaymentMethodId: recurring_id},
      shopperReference: shopper_ref,
      recurringProcessingModel: "Subscription",
      shopperInteraction: "ContAuth"
    }

    Req.post("#{api_url(creds)}/payments", json: body, headers: headers(creds))
  end

  @impl true
  def bill_usage_summary(sub, summary, creds) do
    customer = Bling.customer_from_stripe_id(sub.customer_id) || %{stripe_id: to_string(sub.customer_id), payment_id: nil}
    rates = creds[:overage_rates] || creds["overage_rates"] || %{}

    total_cents =
      Enum.reduce(summary, 0, fn {event_name, total_qty}, acc ->
        unit_cents = Map.get(rates, event_name, 50)
        acc + Decimal.to_integer(Decimal.round(total_qty)) * unit_cents
      end)

    if total_cents > 0 && customer.payment_id do
      case charge_recurring(
             customer.stripe_id,
             customer.payment_id,
             total_cents,
             "USD",
             "overage_#{sub.id}_#{System.os_time(:second)}",
             creds
           ) do
        {:ok, %{status: 200, body: %{"resultCode" => code}}} when code in ["Authorised", "Received"] ->
          :ok

        {:ok, %{body: err}} ->
          {:error, err}

        {:error, err} ->
          {:error, err}
      end
    else
      :ok
    end
  end

  @impl true
  def handle_webhook(conn, _raw_body, _creds) do
    items = get_in(conn.body_params, ["notificationItems"]) || []

    Enum.each(items, fn %{"NotificationRequestItem" => item} ->
      if item["eventCode"] == "RECURRING_CONTRACT" && item["success"] == "false" do
        repo = Bling.repo()

        if db_sub = repo.get_by(Bling.subscription(), stripe_id: item["merchantReference"]) do
          Bling.Subscriptions.mark_as_cancelled(db_sub)
        end
      end
    end)

    {:ok, %{received: length(items)}}
  end
end

defmodule Bling.Providers.Braintree do
  @behaviour Bling.Provider
  import Ecto.Changeset

  defp configure(creds) do
    env = to_string(creds[:environment] || creds["environment"] || "sandbox")

    Application.put_env(:braintree, :environment, String.to_atom(env))
    Application.put_env(:braintree, :merchant_id, creds[:merchant_id] || creds["merchant_id"])
    Application.put_env(:braintree, :public_key, creds[:public_key] || creds["public_key"])
    Application.put_env(:braintree, :private_key, creds[:private_key] || creds["private_key"])
  end

  @impl true
  def create_customer(customer, creds) do
    configure(creds)

    params = %{
      id: to_string(customer.id),
      email: Map.get(customer, :email),
      company: Map.get(customer, :name)
    }

    case Braintree.Customer.create(params) do
      {:ok, bt_customer} -> {:ok, bt_customer.id}
      {:error, err} -> {:error, err}
    end
  end

  @impl true
  def sync_plans(creds) do
    configure(creds)

    case Braintree.Plan.all() do
      {:ok, plans} ->
        Enum.each(plans, fn plan ->
          Bling.Plans.upsert_plan(%{
            provider: "braintree",
            stripe_price_id: plan.id,
            stripe_product_id: plan.id,
            name: plan.name,
            description: plan.description,
            unit_amount: trunc(Decimal.to_float(Decimal.new(to_string(plan.price))) * 100),
            currency: String.downcase(plan.currency_iso_code || "usd"),
            interval: if(plan.billing_frequency == 12, do: "year", else: "month"),
            usage_type: "licensed",
            active: true
          })
        end)

        :ok

      {:error, err} ->
        {:error, err}
    end
  end

  @impl true
  def create_checkout_session(customer, %{plan: plan}, opts, _creds) do
    type = Bling.customer_type_from_struct(customer)
    return_to = Keyword.get(opts, :success_url, "/settings/billing")
    query = URI.encode_query(%{plan: plan.stripe_price_id, return_to: return_to})

    {:ok, %{url: "/billing/#{type}/#{customer.id}/finalize?#{query}"}}
  end

  @impl true
  def swap_subscription(_customer, sub_id, %{plan: new_plan}, creds) do
    configure(creds)

    case Braintree.Subscription.update(sub_id, %{plan_id: new_plan.stripe_price_id}) do
      {:ok, bt_sub} ->
        repo = Bling.repo()

        if db_sub = repo.get_by(Bling.subscription(), stripe_id: sub_id) do
          db_sub |> change(%{stripe_status: "active", ends_at: nil}) |> repo.update!()
        end

        {:ok, bt_sub}

      {:error, err} ->
        {:error, err}
    end
  end


  @impl true
  def cancel_subscription(sub, _opts, creds) do
    configure(creds)

    with {:ok, bt_sub} <- Braintree.Subscription.find(sub.stripe_id) do
      ends_at =
        case bt_sub.billing_period_end_date do
          %Date{} = d -> DateTime.new!(d, ~T[23:59:59], "Etc/UTC")
          _ -> DateTime.utc_now() |> DateTime.truncate(:second)
        end

      {:ok, %{ends_at: ends_at}}
    end
  end

  @impl true
  def cancel_subscription_now(sub, _opts, creds) do
    configure(creds)

    with {:ok, _} <- Braintree.Subscription.cancel(sub.stripe_id) do
      {:ok, %{stripe_status: "canceled"}}
    end
  end

  @impl true
  def resume_subscription(_sub, _opts, _creds) do
    {:ok, %{stripe_status: "active"}}
  end

  @impl true
  def record_meter_event(customer, event_name, quantity, opts, _creds) do
    Bling.UsageRecord.record(customer, :braintree, event_name, quantity, opts)
  end

  @impl true
  def billing_portal_url(customer, return_url, _creds) do
    type = Bling.customer_type_from_struct(customer)
    query = URI.encode_query(%{return_to: return_url})
    {:ok, "/billing/#{type}/#{customer.id}/finalize?#{query}"}
  end

  @impl true
  def create_setup_token(customer, creds) do
    configure(creds)

    params =
      if customer.stripe_id,
        do: %{customer_id: customer.stripe_id},
        else: %{}

    case Braintree.ClientToken.generate(params) do
      {:ok, token} -> {:ok, %{client_secret: token}}
      {:error, err} -> {:error, err}
    end
  end

  @impl true
  def retrieve_intent(customer, _params, creds) do
    case create_setup_token(customer, creds) do
      {:ok, %{client_secret: token}} ->
        {:ok,
         %{
           payment_intent: nil,
           setup_intent: %{
             id: "bt_setup_#{customer.id}",
             client_secret: token,
             status: "requires_payment_method"
           }
         }}

      {:error, err} ->
        {:error, err}
    end
  end

  @impl true
  def store_payment_method(customer, nonce, opts, creds) do
    configure(creds)
    repo = Bling.repo()

    customer =
      if customer.stripe_id do
        customer
      else
        {:ok, bt_id} = create_customer(customer, creds)
        customer |> change(%{stripe_id: bt_id}) |> repo.update!()
      end

    pm_params = %{
      customer_id: customer.stripe_id,
      payment_method_nonce: nonce,
      options: %{make_default: true}
    }

    with {:ok, pm} <- Braintree.PaymentMethod.create(pm_params) do
      updated_customer =
        customer
        |> change(%{
          payment_id: pm.token,
          payment_type: "card",
          payment_last_four: Map.get(pm, :last_4)
        })
        |> repo.update!()

      if plan_id = opts["plan"] do
        create_braintree_subscription(updated_customer, pm.token, plan_id)
      end

      {:ok, updated_customer}
    end
  end

  defp create_braintree_subscription(customer, payment_method_token, plan_id) do
    repo = Bling.repo()

    case Braintree.Subscription.create(%{
           payment_method_token: payment_method_token,
           plan_id: plan_id
         }) do
      {:ok, bt_sub} ->
        db_sub =
          customer
          |> Ecto.build_assoc(:subscriptions, %{
            name: "default",
            provider: "braintree",
            stripe_id: bt_sub.id,
            stripe_status: "active"
          })
          |> repo.insert!()

        Ecto.build_assoc(db_sub, :subscription_items, %{
          stripe_id: "#{bt_sub.id}_base",
          stripe_product_id: plan_id,
          stripe_price_id: plan_id,
          quantity: 1
        })
        |> repo.insert!()

      {:error, _err} ->
        :error
    end
  end

  @impl true
  def bill_usage_summary(sub, summary, creds) do
    configure(creds)

    add_ons =
      Enum.map(summary, fn {event_name, total_qty} ->
        %{inherited_from_id: event_name, quantity: Decimal.to_integer(Decimal.round(total_qty))}
      end)

    case Braintree.Subscription.update(sub.stripe_id, %{add_ons: %{add: add_ons}}) do
      {:ok, _} -> :ok
      {:error, err} -> {:error, err}
    end
  end

  @impl true
  def handle_webhook(conn, _raw_body, creds) do
    configure(creds)
    sig = conn.body_params["bt_signature"] || ""
    payload = conn.body_params["bt_payload"] || ""

    case Braintree.WebhookNotification.parse(sig, payload) do
      {:ok, %{kind: kind, subscription: %{id: sub_id}}}
      when kind in ["subscription_canceled", "subscription_expired"] ->
        repo = Bling.repo()

        if db_sub = repo.get_by(Bling.subscription(), stripe_id: sub_id) do
          Bling.Subscriptions.mark_as_cancelled(db_sub)
        end

        {:ok, %{kind: kind}}

      {:ok, notification} ->
        {:ok, notification}

      {:error, err} ->
        {:error, err}
    end
  end
end

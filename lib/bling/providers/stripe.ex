defmodule Bling.Providers.Stripe do
  @behaviour Bling.Provider
  import Ecto.Changeset

  defp stripe_opts(creds) do
    case creds[:api_key] || creds["api_key"] do
      key when is_binary(key) and key != "" -> [api_key: key]
      _ -> []
    end
  end

  @impl true
  def create_customer(customer, creds) do
    bling = Bling.bling()
    params = Bling.Util.maybe_call({bling, :to_stripe_params, [customer]}, %{})

    case Stripe.Customer.create(params, stripe_opts(creds)) do
      {:ok, stripe_customer} -> {:ok, stripe_customer.id}
      {:error, err} -> {:error, err}
    end
  end

  @impl true
  def sync_plans(creds) do
    opts = stripe_opts(creds)
    extra = Map.get(creds, :opts, %{})

    params =
      Map.merge(
        %{active: true, expand: ["data.product", "data.tiers"], limit: 100},
        extra
      )

    with {:ok, %{data: prices}} <- Stripe.Price.list(params, opts) do
      prices

      |> Enum.reject(&Map.has_key?(&1.metadata || %{}, "base_stripe_price_id"))
      |> Enum.each(&upsert_stripe_price(&1, opts))

      :ok
    end
  end

  def upsert_stripe_price(%Stripe.Price{} = price, opts) do
    product =
      case price.product do
        %Stripe.Product{} = prod ->
          prod

        prod_id when is_binary(prod_id) ->
          {:ok, prod} = Stripe.Product.retrieve(prod_id, %{}, opts)
          prod
      end

    metadata = Map.merge(product.metadata || %{}, price.metadata || %{})
    recurring = price.recurring || %{}

    tiers =
      (price.tiers || [])
      |> Enum.map(fn
        %_struct{} = tier -> Map.from_struct(tier)
        tier when is_map(tier) -> tier
      end)

    meter_event =
      case metadata["meter_event_name"] do
        name when is_binary(name) and name != "" ->
          name

        _ ->
          case Map.get(recurring, :meter) do
            m_id when is_binary(m_id) and m_id != "" ->
              case Stripe.Billing.Meter.retrieve(m_id, %{}, opts) do
                {:ok, %{event_name: ev}} -> ev
                _ -> nil
              end

            _ ->
              nil
          end
      end

    Bling.Plans.upsert_plan(%{
      provider: "stripe",
      stripe_price_id: price.id,
      stripe_product_id: product.id,
      name: product.name,
      description: product.description,
      unit_amount: price.unit_amount,
      unit_amount_decimal: price.unit_amount_decimal,
      currency: price.currency,
      interval: Map.get(recurring, :interval),
      billing_scheme: price.billing_scheme || "per_unit",
      usage_type: Map.get(recurring, :usage_type) || "licensed",
      meter_event_name: meter_event,
      tiers: tiers,
      active: price.active && product.active,
      metadata: metadata
    })
  end

  @impl true
  def create_checkout_session(customer, %{plan: base_plan} = tier, opts, creds) do
    overages = Map.get(tier, :overages, [])

    line_items =
      [%{price: base_plan.stripe_price_id, quantity: 1}] ++
        Enum.map(overages, fn o -> %{price: o.stripe_price_id} end)

    params = %{
      mode: "subscription",
      line_items: line_items,
      success_url: Keyword.fetch!(opts, :success_url),
      cancel_url: Keyword.fetch!(opts, :cancel_url),
      client_reference_id: to_string(customer.id),
      metadata: %{organization_id: to_string(customer.id)}
    }

    params =
      if is_binary(customer.stripe_id) and customer.stripe_id != "" do
        Map.put(params, :customer, customer.stripe_id)
      else
        params
      end

    case Stripe.Checkout.Session.create(params, stripe_opts(creds)) do
      {:ok, %{url: url}} -> {:ok, %{url: url}}
      {:error, err} -> {:error, err}
    end
  end

  @impl true
  def swap_subscription(_customer, sub_id, %{plan: new_base} = tier, creds) do
    opts = stripe_opts(creds)
    new_overages = Map.get(tier, :overages, [])

    with {:ok, %Stripe.Subscription{items: %{data: current_items}}} <-
           Stripe.Subscription.retrieve(sub_id, %{}, opts) do
      deletions =
        Enum.map(current_items, fn item ->
          is_metered =
            get_in(item, [Access.key(:price), Access.key(:recurring), Access.key(:usage_type)]) ==
              "metered"

          if is_metered do
            %{id: item.id, deleted: true, clear_usage: false}
          else
            %{id: item.id, deleted: true}
          end
        end)

      additions =
        [%{price: new_base.stripe_price_id, quantity: 1}] ++
          Enum.map(new_overages, fn o -> %{price: o.stripe_price_id} end)

      Stripe.Subscription.update(
        sub_id,
        %{
          items: deletions ++ additions,
          proration_behavior: "create_prorations"
        },
        opts
      )
    end
  end

  @impl true
  def record_meter_event(%{stripe_id: nil}, _event_name, _value, _opts, _creds) do
    {:error, :no_stripe_customer}
  end

  def record_meter_event(%{stripe_id: stripe_customer_id}, event_name, value, opts, creds)
      when is_binary(stripe_customer_id) do
    timestamp = Keyword.get(opts, :timestamp, System.os_time(:second))
    identifier = Keyword.get(opts, :identifier)
    req_opts = Keyword.merge(stripe_opts(creds), Keyword.get(opts, :stripe, []))

    params =
      %{
        event_name: event_name,
        timestamp: timestamp,
        payload: %{
          "stripe_customer_id" => stripe_customer_id,
          "value" => to_string(value)
        }
      }
      |> then(fn m -> if identifier, do: Map.put(m, :identifier, identifier), else: m end)

    Stripe.Billing.MeterEvent.create(params, req_opts)
  end

  @impl true
  def billing_portal_url(customer, return_url, creds) do
    case Stripe.BillingPortal.Session.create(
           %{customer: customer.stripe_id, return_url: return_url},
           stripe_opts(creds)
         ) do
      {:ok, %{url: url}} -> {:ok, url}
      {:error, err} -> {:error, err}
    end
  end

  @impl true
  def create_setup_token(customer, creds) do
    params = %{customer: customer.stripe_id, usage: "off_session"}

    case Stripe.SetupIntent.create(params, stripe_opts(creds)) do
      {:ok, intent} -> {:ok, %{client_secret: intent.client_secret}}
      {:error, err} -> {:error, err}
    end
  end

  @impl true
  def retrieve_intent(customer, params, creds) do
    opts = stripe_opts(creds)

    setup_intent =
      with id when is_binary(id) <- Map.get(params, "setup_intent"),
           {:ok, intent} <- Stripe.SetupIntent.retrieve(id, %{}, opts),
           true <- intent.customer == customer.stripe_id do
        Map.take(intent, [:id, :client_secret, :status, :payment_method])
      else
        _ -> nil
      end

    payment_intent =
      with id when is_binary(id) <- Map.get(params, "payment_intent"),
           {:ok, intent} <- Stripe.PaymentIntent.retrieve(id, %{}, opts),
           true <- intent.customer == customer.stripe_id do
        Map.take(intent, [:id, :client_secret, :amount, :currency, :status])
      else
        _ -> nil
      end

    {:ok, %{setup_intent: setup_intent, payment_intent: payment_intent}}
  end

  @impl true
  def store_payment_method(customer, payment_method_id, creds) do
    opts = stripe_opts(creds)
    repo = Bling.repo()

    with {:ok, _} <-
           Stripe.Customer.update(
             customer.stripe_id,
             %{invoice_settings: %{default_payment_method: payment_method_id}},
             opts
           ),
         {:ok, pm} <- Stripe.PaymentMethod.retrieve(payment_method_id, %{}, opts) do
      normalized = Bling.PaymentMethod.from_source(pm)

      updated =
        customer
        |> change(%{
          payment_id: normalized.id,
          payment_type: normalized.type,
          payment_last_four: normalized.last_four
        })
        |> repo.update!()

      {:ok, updated}
    end
  end

  @impl true
  def bill_usage_summary(_sub, _summary, _creds), do: :ok

  @impl true
  def handle_webhook(conn, raw_body, creds) do
    secret =
      creds[:webhook_secret] || creds["webhook_secret"] ||
        Application.get_env(:stripity_stripe, :webhook_secret)

    sig = Plug.Conn.get_req_header(conn, "stripe-signature") |> List.first() || ""

    with {:ok, event} <- Stripe.Webhook.construct_event(raw_body, sig, secret) do
      Bling.StripeWebhookHandler.handle_event(event)
      {:ok, event}
    end
  end
end

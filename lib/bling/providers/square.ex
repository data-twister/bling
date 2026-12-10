defmodule Bling.Providers.Square do
  @behaviour Bling.Provider
  import Ecto.Changeset

  @base_url "https://squareup.com"
  @sandbox_url "https://squareupsandbox.com"

  defp api_url(creds) do
    if to_string(creds[:environment] || creds["environment"]) == "production",
      do: @base_url,
      else: @sandbox_url
  end

  defp headers(creds) do
    token = creds[:api_key] || creds["api_key"] || ""
    [{"authorization", "Bearer #{token}"}, {"square-version", "2024-11-20"}]
  end

  @impl true
  def create_customer(customer, creds) do
    body = %{
      idempotency_key: "cust_#{customer.id}",
      email_address: Map.get(customer, :email),
      company_name: Map.get(customer, :name),
      reference_id: to_string(customer.id)
    }

    case Req.post("#{api_url(creds)}/customers", json: body, headers: headers(creds)) do
      {:ok, %{status: 200, body: %{"customer" => %{"id" => id}}}} -> {:ok, id}
      {:ok, %{body: err}} -> {:error, err}
      {:error, err} -> {:error, err}
    end
  end

  @impl true
  def sync_plans(creds) do
    url = "#{api_url(creds)}/catalog/list?types=SUBSCRIPTION_PLAN_VARIATION"

    case Req.get(url, headers: headers(creds)) do
      {:ok, %{status: 200, body: body}} ->
        (body["objects"] || [])
        |> Enum.each(fn obj ->
          var = obj["subscription_plan_variation_data"] || %{}
          phase = List.first(var["phases"] || []) || %{}
          money = get_in(phase, ["pricing", "price_money"]) || %{}

          Bling.Plans.upsert_plan(%{
            provider: "square",
            stripe_price_id: obj["id"],
            stripe_product_id: var["subscription_plan_id"] || obj["id"],
            name: var["name"] || "Square Plan",
            unit_amount: money["amount"] || 0,
            currency: String.downcase(money["currency"] || "usd"),
            interval: if(phase["cadence"] == "ANNUAL", do: "year", else: "month"),
            usage_type: "licensed",
            active: !(obj["is_deleted"] || false)
          })
        end)

        :ok

      {:ok, %{body: err}} ->
        {:error, err}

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
    body = %{
      idempotency_key: Ecto.UUID.generate(),
      plan_variation_id: new_plan.stripe_price_id
    }

    case Req.post("#{api_url(creds)}/subscriptions/#{sub_id}/swap-plan",
           json: body,
           headers: headers(creds)
         ) do
      {:ok, %{status: 200, body: res}} ->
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
        end

        {:ok, res}

      {:ok, %{body: err}} ->
        {:error, err}

      {:error, err} ->
        {:error, err}
    end
  end

  @impl true
  def cancel_subscription(sub, _opts, creds) do
    case Req.post("#{api_url(creds)}/subscriptions/#{sub.stripe_id}/cancel",
           json: %{},
           headers: headers(creds)
         ) do
      {:ok, %{status: 200, body: %{"subscription" => sq_sub}}} ->
        ends_at =
          case sq_sub["canceled_date"] do
            date_str when is_binary(date_str) ->
              Date.from_iso8601!(date_str) |> DateTime.new!(~T[23:59:59], "Etc/UTC")

            _ ->
              DateTime.utc_now() |> DateTime.truncate(:second)
          end

        {:ok, %{ends_at: ends_at}}

      {:ok, %{body: err}} ->
        {:error, err}

      {:error, err} ->
        {:error, err}
    end
  end

  @impl true
  def cancel_subscription_now(sub, opts, creds), do: cancel_subscription(sub, opts, creds)

  @impl true
  def resume_subscription(sub, _opts, creds) do
    case Req.post("#{api_url(creds)}/subscriptions/#{sub.stripe_id}/resume",
           json: %{},
           headers: headers(creds)
         ) do
      {:ok, %{status: 200}} -> {:ok, %{stripe_status: "active"}}
      {:ok, %{body: err}} -> {:error, err}
      {:error, err} -> {:error, err}
    end
  end


  @impl true
  def record_meter_event(customer, event_name, quantity, opts, _creds) do
    Bling.UsageRecord.record(customer, :square, event_name, quantity, opts)
  end

  @impl true
  def billing_portal_url(customer, return_url, _creds) do
    type = Bling.customer_type_from_struct(customer)
    query = URI.encode_query(%{return_to: return_url})
    {:ok, "/billing/#{type}/#{customer.id}/finalize?#{query}"}
  end

  @impl true
  def create_setup_token(_customer, creds) do
    app_id = creds[:application_id] || creds["application_id"]
    loc_id = creds[:location_id] || creds["location_id"]
    {:ok, %{client_secret: "#{app_id}:#{loc_id}"}}
  end

  @impl true
  def retrieve_intent(customer, _params, creds) do
    {:ok, %{client_secret: secret}} = create_setup_token(customer, creds)

    {:ok,
     %{
       payment_intent: nil,
       setup_intent: %{
         id: "sq_setup_#{customer.id}",
         client_secret: secret,
         status: "requires_payment_method"
       }
     }}
  end

  @impl true
  def store_payment_method(customer, card_nonce, opts, creds) do
    repo = Bling.repo()

    customer =
      if customer.stripe_id do
        customer
      else
        {:ok, sq_id} = create_customer(customer, creds)
        customer |> change(%{stripe_id: sq_id}) |> repo.update!()
      end

    body = %{
      idempotency_key: Ecto.UUID.generate(),
      source_id: card_nonce,
      card: %{customer_id: customer.stripe_id}
    }

    with {:ok, %{status: 200, body: %{"card" => card}}} <-
           Req.post("#{api_url(creds)}/cards", json: body, headers: headers(creds)) do
      updated =
        customer
        |> change(%{
          payment_id: card["id"],
          payment_type: "card",
          payment_last_four: card["last_4"]
        })
        |> repo.update!()

      if plan_id = opts["plan"] do
        create_square_subscription(updated, card["id"], plan_id, creds)
      end

      {:ok, updated}
    else
      {:ok, %{body: err}} -> {:error, err}
      {:error, err} -> {:error, err}
    end
  end

  defp create_square_subscription(customer, card_id, plan_variation_id, creds) do
    repo = Bling.repo()
    location_id = creds[:location_id] || creds["location_id"]

    body = %{
      idempotency_key: Ecto.UUID.generate(),
      location_id: location_id,
      plan_variation_id: plan_variation_id,
      customer_id: customer.stripe_id,
      card_id: card_id
    }

    case Req.post("#{api_url(creds)}/subscriptions", json: body, headers: headers(creds)) do
      {:ok, %{status: 200, body: %{"subscription" => sq_sub}}} ->
        db_sub =
          customer
          |> Ecto.build_assoc(:subscriptions, %{
            name: "default",
            provider: "square",
            stripe_id: sq_sub["id"],
            stripe_status: "active"
          })
          |> repo.insert!()

        Ecto.build_assoc(db_sub, :subscription_items, %{
          stripe_id: "#{sq_sub["id"]}_base",
          stripe_product_id: plan_variation_id,
          stripe_price_id: plan_variation_id,
          quantity: 1
        })
        |> repo.insert!()

      _ ->
        :error
    end
  end

  @impl true
  def bill_usage_summary(sub, summary, creds) do
    location_id = creds[:location_id] || creds["location_id"]
    customer = Bling.customer_from_stripe_id(sub.customer_id) || %{stripe_id: sub.customer_id, payment_id: nil}
    rates = creds[:overage_rates] || creds["overage_rates"] || %{}

    line_items =
      Enum.map(summary, fn {event_name, total_qty} ->
        unit_cents = Map.get(rates, event_name, 50)

        %{
          name: event_name,
          quantity: to_string(Decimal.round(total_qty)),
          base_price_money: %{amount: unit_cents, currency: "USD"}
        }
      end)

    order_body = %{
      idempotency_key: Ecto.UUID.generate(),
      order: %{
        location_id: location_id,
        customer_id: customer.stripe_id,
        line_items: line_items
      }
    }

    with {:ok, %{status: 200, body: %{"order" => %{"id" => order_id}}}} <-
           Req.post("#{api_url(creds)}/orders", json: order_body, headers: headers(creds)),
         inv_body = %{
           idempotency_key: Ecto.UUID.generate(),
           invoice: %{
             location_id: location_id,
             order_id: order_id,
             primary_recipient: %{customer_id: customer.stripe_id},
             payment_requests: [
               %{
                 request_type: "BALANCE",
                 due_date: Date.to_iso8601(Date.utc_today()),
                 automatic_payment_source: "CARD_ON_FILE",
                 card_id: customer.payment_id
               }
             ]
           }
         },
         {:ok, %{status: 200, body: %{"invoice" => %{"id" => inv_id, "version" => ver}}}} <-
           Req.post("#{api_url(creds)}/invoices", json: inv_body, headers: headers(creds)),
         {:ok, %{status: 200}} <-
           Req.post("#{api_url(creds)}/invoices/#{inv_id}/publish",
             json: %{idempotency_key: Ecto.UUID.generate(), version: ver},
             headers: headers(creds)
           ) do
      :ok
    else
      {:ok, %{body: err}} -> {:error, err}
      {:error, err} -> {:error, err}
    end
  end

  @impl true
  def handle_webhook(conn, _raw_body, _creds) do
    case conn.body_params do
      %{"type" => "subscription.updated", "data" => %{"object" => %{"subscription" => sub}}} ->
        if sub["status"] in ["CANCELED", "DEACTIVATED"] do
          repo = Bling.repo()

          if db_sub = repo.get_by(Bling.subscription(), stripe_id: sub["id"]) do
            Bling.Subscriptions.mark_as_cancelled(db_sub)
          end
        end

        {:ok, sub}

      other ->
        {:ok, other}
    end
  end
end

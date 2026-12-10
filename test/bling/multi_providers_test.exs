defmodule BlingTest.MultiProviderTest do
  use BlingTest.RepoCase

  alias Bling.{Meters, Plans, Provider, UsageRecord}
  alias Bling.Subscriptions

  setup do
    Application.put_env(:bling, :provider, :braintree)
    on_exit(fn -> Application.put_env(:bling, :provider, :stripe) end)
    :ok
  end

  test "resolves active provider from config/resolver" do
    assert Provider.active_key() == :braintree
    assert {Bling.Providers.Braintree, _} = Provider.active()

    Application.put_env(:bling, :provider, :square)
    assert Provider.active_key() == :square
    assert {Bling.Providers.Square, _} = Provider.active()
  end

  test "upserts and scopes plans per provider" do
    {:ok, _} =
      Plans.upsert_plan(%{
        provider: "braintree",
        stripe_price_id: "bt_starter",
        stripe_product_id: "bt_prod_1",
        name: "Braintree Starter",
        unit_amount: 2900,
        currency: "usd",
        interval: "month",
        usage_type: "licensed",
        metadata: %{"compute_units_limit" => "500"}
      })

    {:ok, _} =
      Plans.upsert_plan(%{
        provider: "square",
        stripe_price_id: "sq_starter",
        stripe_product_id: "sq_prod_1",
        name: "Square Starter",
        unit_amount: 2900,
        currency: "usd",
        interval: "month",
        usage_type: "licensed"
      })

    Application.put_env(:bling, :provider, :braintree)
    assert [%{name: "Braintree Starter"}] = Plans.list_active()

    Application.put_env(:bling, :provider, :square)
    assert [%{name: "Square Starter"}] = Plans.list_active()
  end

  test "records, deduplicates, aggregates, and marks usage records invoiced" do
    user = create_user()

    assert {:ok, _} =
             Meters.record_event(user, "hotel_booking", 1,
               provider: :braintree,
               identifier: "booking_1"
             )

    # Duplicate idempotency key should be ignored
    assert {:ok, _} =
             Meters.record_event(user, "hotel_booking", 1,
               provider: :braintree,
               identifier: "booking_1"
             )

    assert {:ok, _} =
             Meters.record_event(user, "hotel_platform_overage_cu", 12,
               provider: :braintree,
               identifier: "cu_1"
             )

    summary = Map.new(UsageRecord.unbilled_summary(user.id, :braintree))
    assert Decimal.equal?(summary["hotel_booking"], Decimal.new(1))
    assert Decimal.equal?(summary["hotel_platform_overage_cu"], Decimal.new(12))

    UsageRecord.mark_invoiced!(user.id, :braintree)
    assert UsageRecord.unbilled_summary(user.id, :braintree) == []
  end

  test "resolves active subscription and lifecycle across non-stripe providers" do
    user = create_user()

    sub =
      create_subscription(user, %{
        provider: "adyen",
        stripe_id: "adyen_sub_test_1",
        stripe_status: "active"
      })

    assert Bling.active_subscription(user).id == sub.id
    assert Subscriptions.active?(sub) == true
    assert Subscriptions.valid?(sub) == true

    # record_event routes to the subscription's provider (:adyen) even if global config is :braintree
    assert {:ok, _} = Bling.record_event(user, "api_call", 5, identifier: "adyen_evt_1")
    summary = Map.new(UsageRecord.unbilled_summary(user.id, :adyen))
    assert Decimal.equal?(summary["api_call"], Decimal.new(5))

    # Cancel (grace period) -> Resume -> Cancel Now
    sub = Subscriptions.cancel(sub)
    assert Subscriptions.canceled?(sub) == true

    sub = Subscriptions.resume(sub)
    assert Subscriptions.recurring?(sub) == true
    assert sub.ends_at == nil

    sub = Subscriptions.cancel_now(sub)
    assert sub.stripe_status == "canceled"
    assert Subscriptions.active?(sub) == false
    assert Subscriptions.valid?(sub) == false
    assert Bling.active_subscription(user) == nil
  end

end

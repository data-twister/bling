defmodule BlingTest.MultiProviderTest do
  use BlingTest.RepoCase

  alias Bling.{Meters, Plans, Provider, UsageRecord}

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
end

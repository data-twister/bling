# lib/bling/plans.ex
defmodule Bling.Plans do
  import Ecto.Query

  def list_active(provider \\ nil) do
    plan_schema = Bling.plan()
    active_provider = to_string(provider || Bling.Provider.active_key())

    Bling.repo().all(
      from p in plan_schema,
        where: p.active == true and p.provider == ^active_provider,
        order_by: [asc: p.unit_amount]
    )
  end

  def sync_all(opts \\ %{}) do
    {mod, creds} = Bling.Provider.active()
    mod.sync_plans(Map.put(creds, :opts, opts))
  end

  def list_pricing_tiers(provider \\ nil) do
    active_plans = list_active(provider)

    {licensed, metered} =
      Enum.split_with(active_plans, fn plan -> plan.usage_type == "licensed" end)

    overages_by_product = Enum.group_by(metered, & &1.stripe_product_id)

    Enum.map(licensed, fn base_plan ->
      %{
        plan: base_plan,
        overages: Map.get(overages_by_product, base_plan.stripe_product_id, [])
      }
    end)
  end

  @doc """
  Upserts a normalized plan map for any provider (:stripe, :braintree, :square).
  """
  def upsert_plan(attrs) do
    plan_schema = Bling.plan()

    plan_schema
    |> struct()
    |> plan_schema.changeset(attrs)
    |> Bling.repo().insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:provider, :stripe_price_id]
    )
  end

  def upsert_from_stripe(%Stripe.Price{} = price) do
    Bling.Providers.Stripe.upsert_stripe_price(price, [])
  end

end

## 0.4.x -> 0.6.0

0.6.0 introduces multi-provider billing support (**Stripe**, **Braintree**, **Square**, **Adyen**, and dynamically loaded provider plugins), runtime provider resolution via `provider_resolver`, a unified `Bling.WebhookPlug` with legacy `/webhooks/stripe` fallback, and local metered usage tracking (`Bling.UsageRecord`) for non-Stripe gateways.

### 1. Update Dependencies in `mix.exs`

```elixir
def deps do
  [
    {:bling, github: "mitherealpub/bling"},
    {:stripity_stripe, "~> 3.3.0"},
    {:braintree, "~> 0.17"},
    {:req, "~> 0.5"}
  ]
end
```

### 2. Run the Multi-Provider Database Migration

```elixir
defmodule MyApp.Repo.Migrations.AddMultiProviderToBling do
  use Ecto.Migration

  def change do
    alter table(:plans) do
      add :provider, :string, default: "stripe", null: false
    end

    alter table(:subscriptions) do
      add :provider, :string, default: "stripe", null: false
    end

    drop_if_exists unique_index(:plans, [:stripe_price_id])
    create unique_index(:plans, [:provider, :stripe_price_id])
    create index(:subscriptions, [:provider])

    create table(:bling_usage_records, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :customer_id, :string, null: false
      add :customer_type, :string, null: false
      add :provider, :string, null: false
      add :event_name, :string, null: false
      add :quantity, :decimal, null: false
      add :idempotency_key, :string, null: false
      add :invoiced_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:bling_usage_records, [:idempotency_key])
    create index(:bling_usage_records, [:customer_id, :invoiced_at])
  end
end
```

### 3. Update Your Local `Plan` and `Subscription` Schemas

Add `field :provider, :string, default: "stripe"` to both `MyApp.Subscriptions.Plan` and `MyApp.Subscriptions.Subscription`, and update `Plan`'s unique constraint to `unique_constraint([:provider, :stripe_price_id])`.

### 4. Configure `provider_resolver` (Optional)

```elixir
config :bling,
  bling: MyApp.Bling,
  repo: MyApp.Repo,
  provider: :braintree, # fallback if provider_resolver is omitted
  provider_resolver: MyApp.Billing.ProviderResolver,
  customers: [user: MyApp.Accounts.User],
  subscription: MyApp.Subscriptions.Subscription,
  subscription_item: MyApp.Subscriptions.SubscriptionItem,
  plan: MyApp.Subscriptions.Plan
```

### 5. Replace `Stripe.WebhookPlug` with `Bling.WebhookPlug`

In `lib/my_app_web/endpoint.ex`, mount `Bling.WebhookPlug` **after** `Plug.Parsers` (ensure your body reader caches `conn.assigns[:raw_body]`):

```diff
- plug Stripe.WebhookPlug,
-   at: "/webhooks/stripe",
-   handler: Bling.StripeWebhookHandler,
-   secret: {Application, :get_env, [:stripity_stripe, :webhook_secret]}

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library(),
    body_reader: {MyAppWeb.Plugs.CacheRawBodyPlug, :read_body, []}

+ plug Bling.WebhookPlug
```

`Bling.WebhookPlug` keeps your existing **`POST /webhooks/stripe`** URL working automatically with zero changes in your Stripe dashboard, while also handling `/webhooks/billing/stripe`, `/webhooks/billing/braintree`, `/webhooks/billing/square`, `/webhooks/billing/adyen`, and `/webhooks/billing/:slug`.

### 6. Rebuild & Copy Frontend Assets

Run `mix bling.assets` in your host app to copy the updated multi-provider Svelte/JS bundle (`priv/static/assets/bling`).

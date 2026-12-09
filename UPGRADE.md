Upgrading


0.4.x -> 0.5.0

0.5.0 introduces multi-provider billing support (Stripe, Braintree, and Square), runtime provider resolution via provider_resolver, a unified Bling.WebhookPlug, and local metered usage tracking (Bling.UsageRecord) for non-Stripe gateways.

1. Update Dependencies in mix.exs

Add {:braintree, "~> 0.17"} and {:req, "~> 0.5"} alongside bling:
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

2. Run the Multi-Provider Database Migration

Create and run a migration to add provider to plans and subscriptions, update the plans unique index to [:provider, :stripe_price_id], and create bling_usage_records:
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

3. Update Your Local Plan and Subscription Schemas

Add field :provider, :string, default: "stripe" to both MyApp.Subscriptions.Plan and MyApp.Subscriptions.Subscription, and update Plan's unique constraint to unique_constraint([:provider, :stripe_price_id]).

4. Configure provider_resolver (Optional)

To switch active billing providers (:stripe, :braintree, or :square) and rotate credentials from an ETS cache or database at runtime, add provider_resolver to config/config.exs:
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

5. Replace Stripe.WebhookPlug with Bling.WebhookPlug

In lib/my_app_web/endpoint.ex, mount Bling.WebhookPlug after Plug.Parsers (ensure your body reader caches conn.assigns[:raw_body]):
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
Update your webhook URLs in your provider dashboards to:
• Stripe: POST /webhooks/billing/stripe
• Braintree: POST /webhooks/billing/braintree
• Square: POST /webhooks/billing/square

6. Rebuild & Copy Frontend Assets

Run mix bling.assets in your host app to copy the updated multi-provider Svelte/JS bundle (priv/static/assets/bling).

0.2.0 -> 0.3.0

0.3.0 removed the need to have use Bling inside of your local lib/my_app/bling.ex module. This simplifies things by moving everything to a config key where it is more easily accessible.
1. Move your use Bling config from your lib/my_app/bling.ex module to config/config.exs:
```diff
defmodule MyApp.Bling do
-  use Bling,
-    repo: MyApp.Repo,
-    customers: [user: MyApp.Accounts.User],
-    subscription: MyApp.Subscriptions.Subscription,
-    subscription_item: MyApp.Subscriptions.SubscriptionItem
end
```
```elixir
config :bling,
  bling: MyApp.Bling, # Make sure to add this line as well
  repo: MyApp.Repo,
  customers: [user: MyApp.Accounts.User],
  subscription: MyApp.Subscriptions.Subscription,
  subscription_item: MyApp.Subscriptions.SubscriptionItem
```
2. Remove the Bling.Plug plug from your routes file
```diff
pipeline :browser do
  plug :accepts, ["html"]
  plug :fetch_session
  plug :fetch_live_flash
  plug :put_root_layout, {BankrollCheckoutWeb.Layouts, :root}
  plug :protect_from_forgery
  plug :put_secure_browser_headers
  plug :fetch_current_user
- plug Bling.Plug, bling: MyApp.Bling
end
```
3. Delete your local my_app_web/stripe_webhook_handler.ex and replace the reference in my_app_web/endpoint.ex with the bling version:
```diff
plug Stripe.WebhookPlug,
    at: "/webhooks/stripe",
-   handler: MyApp.StripeWebhookHandler,
+   handler: Bling.StripeWebhookHandler,
    secret: {Application, :get_env, [:stripity_stripe, :webhook_secret]}
```
4. Replace any references to MyApp.Bling.module_from_customer_type, MyApp.Bling.customer_type_from_struct, and MyApp.Bling.customer_from_stripe_id with Bling.module_from_customer_type, Bling.customer_type_from_struct, and Bling.customer_from_stripe_id respectively.
5. Implement the Bling behaviour in lib/my_app/bling.ex to ensure you have all of the proper callbacks.
```elixir
defmodule MyApp.Bling do
  @behaviour Bling
end
```

0.1.1 -> 0.2.0

0.2.0 introduced a new field trial_ends_at to your customer tables to accommodate generic trials.
1. Create a migration to add this to your customer tables
```elixir
alter table(:users) do
  add :trial_ends_at, :utc_datetime, null: true
end
```
2. Add the field to the ecto schema
```elixir
schema "users" do
  # ...

  field :trial_ends_at, :utc_datetime
end
```
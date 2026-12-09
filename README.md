Bling

If you'd like a ready-to-go interface for adding subscriptions to your Phoenix applications, check out the free product Bankroll which is built on top of this library.
Bling gives you an easy way to manage common recurring and metered billing scenarios in your own Phoenix app across Stripe, Braintree, and Square using a unified provider architecture and runtime cache resolver.
This package is almost entirely headless, meaning you are free to implement your subscription management interface however you please. Instead of a prebuilt UI, it provides schemas, provider adapters, and functions to handle these common scenarios:
• Multi-provider billing (**Stripe**, **Braintree** **Square**, **Adyen**, and custom 
• Creating subscriptions, checkout sessions, and billing portal redirects
• Changing plans / swapping tiers
• Cancelling & resuming subscriptions
• Subscription trials (card-upfront and generic trials)
• Multiple subscriptions per customer
• Subscriptions with quantities (per-seat)
• Metered usage tracking (`Stripe Billing Meters` for Stripe; `Bling.UsageRecord` local metering ledger for Braintree, Square, Adyen, and custom providers)
• Checking subscription status (active?, trial?, grace_period?, ended?)
• Saving a customer's default payment method
• Using any Ecto schema as a customer (User, Organization, Team, etc.)
• Responding to webhooks across all providers via `Bling.WebhookPlug` (including legacy `/webhooks/stripe` compatibility)
• An isolated payment & setup resolution page (`/billing/:customer_type/:customer_id/finalize`) supporting Stripe Elements, Braintree Drop-in, Square Web Payments, and Adyen Drop-in
This package is influenced heavily by Laravel Cashier.

Table of Contents

• Installation
• Multi-Provider Configuration & Cache Resolver
• Deploying
• Bling Module
• The "finalize" Route
• Customers
	• Registering a New Customer Entity
	• Payment Methods
• Subscriptions
	• Creating Subscriptions
	• Subscription Quantities
	• Trial Periods
	• Multiple Subscriptions
	• Changing Prices / Plans
	• Cancelling & Resuming
	• Checking Subscription Status
• Plans
• Metered Usage & Overages
• Webhooks
• Payment Failure Notifications
• Contributing

Installation

Add bling and the gateway libraries to your dependencies in mix.exs:
```elixir
def deps do
  [
    {:bling, github: "mitherealpub/bling"},
    {:stripity_stripe, "~> 3.3"},
    {:braintree, "~> 0.17"},
    {:req, "~> 0.5"}
  ]
end
```
Configure your generated modules and optional provider_resolver in config/config.exs:
```elixir
config :bling,
  bling: MyApp.Bling,
  repo: MyApp.Repo,
  provider: :braintree, # fallback if provider_resolver is not set (:stripe | :braintree | :square)
  provider_resolver: MyApp.Billing.ProviderResolver,
  customers: [user: MyApp.Accounts.User],
  subscription: MyApp.Subscriptions.Subscription,
  subscription_item: MyApp.Subscriptions.SubscriptionItem,
  plan: MyApp.Subscriptions.Plan
```
Run the install task. This will generate:
• A migration creating subscriptions, subscription_items, plans (with :provider), and bling_usage_records
• Subscription, SubscriptionItem, and Plan Ecto schemas
• Your MyApp.Bling callback module
• Prebuilt frontend assets (priv/static/assets/bling)
```shell
mix bling.install
```
Create a migration to add the required billing columns to your customer table (e.g., users or organizations):
```shell
mix bling.customer users
```
Add the billing fields and association to your customer Ecto schema:
```elixir
defmodule MyApp.Accounts.User do
  use Ecto.Schema

  schema "users" do
    # ...

    field :stripe_id, :string # stores the external customer ID for Stripe, Braintree, or Square
    field :trial_ends_at, :utc_datetime
    field :payment_type, :string
    field :payment_id, :string
    field :payment_last_four, :string

    has_many :subscriptions, MyApp.Subscriptions.Subscription,
      foreign_key: :customer_id,
      where: [customer_type: "user"],
      defaults: [customer_type: "user"]
  end
end
```
Enable route helpers in lib/my_app_web.ex:
```elixir
defmodule MyAppWeb do
  def router do
    quote do
      use Phoenix.Router, helpers: true
      # ...
```
Mount bling_routes/1 in your router.ex:
```elixir
defmodule MyAppWeb.Router do
  import Bling.Router

  scope "/" do
    pipe_through [:browser, :require_authenticated_user]

    bling_routes()
  end
end
```
Mount Bling.WebhookPlug in your endpoint.ex after Plug.Parsers (ensure your body reader caches conn.assigns[:raw_body] for Stripe signature verification):
```elixir
defmodule MyAppWeb.Endpoint do
  # ...

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library(),
    body_reader: {MyAppWeb.Plugs.CacheRawBodyPlug, :read_body, []}

  plug Bling.WebhookPlug
```

Multi-Provider Configuration & Cache Resolver

Bling supports switching active billing providers (:stripe, :braintree, or :square) and rotating API credentials at runtime from an ETS cache or database without restarting your application.
Implement a provider_resolver module exposing current_provider/1 and credentials/1:
```elixir
Implement a `provider_resolver` module exposing `current_provider/1` and `credentials/1` (plus optional `module_for/1` and `resolve_slug/1` if you hot-load dynamically compiled provider plugins):

```elixir
defmodule MyApp.Billing.ProviderResolver do
  @built_in [:stripe, :braintree, :square, :adyen]

  def current_provider(_context \\ nil) do
    case MyApp.Settings.get(:active_billing_provider) do
      p when p in @built_in -> p
      p when is_atom(p) and not is_nil(p) -> p
      _ -> :braintree
    end
  end

  def credentials(provider) do
    MyApp.Settings.get(:"billing_credentials_#{provider}") || %{}
  end

  # Optional: resolve dynamically compiled/signed provider modules by key or webhook slug
  def module_for(provider_key), do: MyApp.ProviderRegistry.fetch_module!(provider_key)
  def resolve_slug(slug), do: MyApp.ProviderRegistry.resolve_slug(slug)
end
```

### Expected Credential Map Keys per Provider

- **`:stripe`**: `%{api_key: "sk_...", public_key: "pk_...", webhook_secret: "whsec_..."}`
- **`:braintree`**: `%{environment: "sandbox" | "production", merchant_id: "...", public_key: "...", private_key: "..."}`
- **`:square`**: `%{environment: "sandbox" | "production", api_key: "...", application_id: "...", location_id: "...", overage_rates: %{"event_name" => 50}}`
- **`:adyen`**: `%{environment: "test" | "production", api_key: "...", client_key: "...", merchant_account: "...", live_url_prefix: "...", overage_rates: %{"event_name" => 50}}`

```

Expected Credential Map Keys per Provider

• :stripe: %{api_key: "sk_...", public_key: "pk_...", webhook_secret: "whsec_..."}
• :braintree: %{environment: "sandbox" | "production", merchant_id: "...", public_key: "...", private_key: "..."}
• :square: %{environment: "sandbox" | "production", api_key: "...", application_id: "...", location_id: "...", overage_rates: %{"event_name" => 50}}
Existing subscriptions store their pinned provider column ("stripe", "braintree", or "square"), ensuring that switching your active provider for new checkouts never disrupts metering or plan swaps on existing subscribers.

Deploying

The mix bling.install command should only be run once.
If you modify any frontend files in assets/src/, rebuild the bundle with npx vite build and run mix bling.assets during deployment so priv/static/assets/bling is up to date.

Bling Module

Top-level helpers delegate automatically to the active cached provider (or the subscription's pinned provider):
```elixir
# Create a checkout URL (Stripe Checkout URL or Braintree/Square /finalize URL)
{:ok, %{url: checkout_url}} =
  Bling.checkout_session(customer, tier,
    success_url: "https://example.com/settings/billing",
    cancel_url: "https://example.com/settings/billing"
  )

# Swap an existing subscription to a new tier using its pinned provider
{:ok, _sub} = Bling.swap_subscription(customer, subscription, new_tier)

# Get the billing portal or payment-method management URL
{:ok, portal_url} = Bling.billing_portal_url(customer, "https://example.com/settings/billing")

# Lookup helpers
MyApp.Accounts.User = Bling.module_from_customer_type("user")
"user" = Bling.customer_type_from_struct(%MyApp.Accounts.User{})
%MyApp.Accounts.User{} = Bling.customer_from_stripe_id("cus_1234")
```

Project Callback Module (MyApp.Bling)

Implement can_manage_billing?/2 in your MyApp.Bling module to authorize access to /billing/:customer_type/:customer_id/*:
```elixir
defmodule MyApp.Bling do
  @behaviour Bling

  def can_manage_billing?(conn, customer), do: true
  def to_stripe_params(customer), do: %{email: customer.email}
  def tax_rate_ids(_customer), do: []
  def handle_stripe_webhook_event(_event), do: :ok
end
```

The "finalize" Route

GET /billing/:customer_type/:customer_id/finalize handles payment confirmation, 3DS authentication, and payment method collection across all 3 providers:
• Stripe: Renders Stripe Elements to confirm PaymentIntent (?payment_intent=pi_xxx) or attach a SetupIntent (?setup_intent=si_xxx).
• Braintree: Renders Braintree Drop-in UI using a server-generated client token, saves the card nonce, and activates the selected ?plan=... subscription.
• Square: Renders Square Web Payments Card SDK, tokenizes the card, saves it on file, and activates the selected ?plan=... subscription.

Customers


Registering a New Customer Entity

When a customer visits any /billing/:customer_type/:customer_id/* route, Bling.Plugs.AssignCustomer automatically creates a customer record in the active billing provider if customer.stripe_id is nil.

Payment Methods

Check whether a customer has a saved payment method on file:
```elixir
Bling.Customers.has_default_payment_method?(customer)
```
For Stripe-specific customer operations (as_stripe_customer/1, create_setup_intent/2, default_payment_method/1), see Bling.Customers.

Subscriptions


Creating Subscriptions

• Multi-Provider (Recommended): Use Bling.checkout_session(customer, tier, opts) to redirect to Stripe Checkout or the Braintree/Square Drop-in finalize flow.
• Direct Stripe API: Use Bling.Customers.create_subscription/2:
```elixir
Bling.Customers.create_subscription(
  customer,
```

## Webhooks

`Bling.WebhookPlug` exposes provider-specific webhook endpoints automatically while preserving backwards compatibility with legacy Stripe endpoints:

- **Stripe (Legacy & Unified):** `POST /webhooks/stripe` and `POST /webhooks/billing/stripe`
- **Braintree:** `POST /webhooks/billing/braintree`
- **Square:** `POST /webhooks/billing/square`
- **Adyen:** `POST /webhooks/billing/adyen`
- **Dynamic Registry Plugins:** `POST /webhooks/billing/:slug` (resolved via `provider_resolver.resolve_slug/1`)

For Stripe, register at least the following events in your Stripe Dashboard:

- `customer.deleted`, `customer.updated`
- `customer.subscription.created`, `customer.subscription.updated`, `customer.subscription.deleted`
- `invoice.payment_action_required`, `invoice.payment.failed`
- `price.created`, `price.updated`, `price.deleted`, `product.updated`

## Payment Failure Notifications

You likely want to notify your customers when a recurring payment fails or requires extra authentication. For Stripe webhooks, implement `handle_stripe_webhook_event/1` in your `MyApp.Bling` module to email customers a link to `/billing/:type/:id/finalize?payment_intent=#{invoice.payment_intent}` when `invoice.payment_action_required` or `invoice.payment.failed` fires:

```elixir
defmodule MyApp.Bling do
  @behaviour Bling

  def handle_stripe_webhook_event(%Stripe.Event{} = event) do
    case event.type do
      "invoice.payment_action_required" ->
        send_payment_failure_email(event.data.object)

      "invoice.payment.failed" ->
        send_payment_failure_email(event.data.object)

      _ ->
        :ok
    end
  end

  defp send_payment_failure_email(%Stripe.Invoice{} = invoice) do
    customer = Bling.customer_from_stripe_id(invoice.customer)
    type = Bling.customer_type_from_struct(customer)

    finalize_url =
      url(~p"/billing/#{type}/#{customer.id}/finalize?payment_intent=#{invoice.payment_intent}")

    email_body = """
    Your payment method requires additional action in order to proceed.

    Please visit the following link to resolve this issue to ensure your subscription remains active:

    #{finalize_url}
    """

    import Swoosh.Email

    new()
    |> to(customer.email)
    |> from({"MyApp", "contact@example.com"})
    |> subject("[Action Required] We failed to process your last payment")
    |> text_body(email_body)
    |> MyApp.Mailer.deliver()

    :ok
  end
end
```

## Contributing

Contributions are always welcome. Please open issues and submit pull requests with proper tests included.

### Running Tests

Start the Postgres container:

```shell
docker compose up -d
```

Run the multi-provider and local metering unit tests (no external API keys required):

```shell
MIX_ENV=test mix ecto.migrate
mix test test/bling/multi_provider_test.exs
```

To run the full Stripe integration suite, configure `config/test.secret.exs` with your test Stripe API key and product/price IDs, then run `mix test`:

```elixir
import Config

config :stripity_stripe, api_key: ""

config :bling, ecto_repos: [BlingTest.Repo]

config :bling, BlingTest.Repo,
  username: "postgres",
  password: "postgres",
  database: "bling_test",
  hostname: "localhost",
  pool: Ecto.Adapters.SQL.Sandbox

config :bling,
  products: [
    pro: "prod_123",
    plus: "prod_456"
  ],
  prices: [
    plus_monthly: "price_123",
    plus_yearly: "price_456",
    pro_monthly: "price_789",
    pro_yearly: "price_abc"
  ]
```

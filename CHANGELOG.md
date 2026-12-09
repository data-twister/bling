# Changelog

All notable changes to this project will be documented in this file.

## - 2026-12-09

### Added
- **Multi-Provider Architecture (`Bling.Provider`):** Added a unified provider behaviour and runtime resolver (`Bling.Provider.active/1` and `Bling.Provider.for_provider/1`) supporting **Stripe**, **Braintree**, **Square**, **Adyen**, and dynamically loaded provider registry plugins via optional `module_for/1` and `resolve_slug/1` resolver callbacks.
- **Braintree Provider (`Bling.Providers.Braintree`):** Implemented customer creation, plan synchronization, Drop-in client token generation, card nonce storage, subscription creation/swapping, add-on overage billing, and webhook verification.
- **Square Provider (`Bling.Providers.Square`):** Implemented REST integration via `Req` for customer creation, catalog plan sync, Web Payments SDK card tokenization, subscriptions, order/invoice overage billing, and webhook handling.
- **Adyen Provider (`Bling.Providers.Adyen`):** Implemented REST integration via `Req` for Checkout Sessions, Web Drop-in card tokenization, recurring subscription charges, overage billing, and webhook handling.
- **Stripe Provider (`Bling.Providers.Stripe`):** Isolated all Stripe API interactions into a dedicated provider adapter implementing `Bling.Provider`.
- **Local Metering Ledger (`Bling.UsageRecord`):** Added the `bling_usage_records` Ecto schema and idempotent event recording (`record/5`, `unbilled_summary/2`, `mark_invoiced!/2`) for non-Stripe providers.
- **Unified Webhook Plug (`Bling.WebhookPlug`):** Added single-plug routing for `/webhooks/billing/stripe`, `/webhooks/billing/braintree`, `/webhooks/billing/square`, `/webhooks/billing/adyen`, dynamic `/webhooks/billing/:slug` registry plugins, and legacy `/webhooks/stripe` fallback.
- **Top-Level Multi-Provider Helpers:** Added `Bling.checkout_session/3`, `Bling.swap_subscription/3`, and `Bling.billing_portal_url/2`.
- **CLI Flag for Plan Sync:** Updated `mix bling.sync_plans` to accept `--provider stripe|braintree|square|adyen` or default to the active cached provider.

### Changed
- **`Bling.Plan` & `Bling.Plans`:** Added `provider` column scoping to active plan queries and updated the unique constraint to `[:provider, :stripe_price_id]`.
- **`Bling.Meters`:** Updated `record_event/4` to route usage events to `Stripe.Billing.MeterEvent` for Stripe subscribers or `Bling.UsageRecord` for Braintree, Square, Adyen, and custom registry subscribers.
- **`Bling.Plugs.AssignCustomer` & `Bling.Controllers.BlingController`:** Updated customer provisioning, setup token creation, intent retrieval, and payment method storage to delegate to the active provider.
- **Frontend Assets & Layouts (`root.html.heex`, `PaymentElement.svelte`, `Finalize.svelte`):** Dynamically loaded Stripe.js, Braintree Drop-in, Square Web Payments SDK, or Adyen Drop-in based on the active provider and updated the Svelte checkout modal to tokenize cards across all four gateways.
- **Install Stubs:** Updated `stubs/subscriptions_migration.exs.stub`, `stubs/subscription_schema.ex.stub`, and `stubs/plan_schema.ex.stub` with `:provider` and `bling_usage_records`.

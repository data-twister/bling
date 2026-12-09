# priv/repo/migrations/20261209000001_add_multi_provider_to_bling.exs (in bling repo)
defmodule BlingTest.Repo.Migrations.AddMultiProviderToBling do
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

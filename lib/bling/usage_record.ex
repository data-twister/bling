defmodule Bling.UsageRecord do
  use Ecto.Schema
  import Ecto.Changeset
  import Ecto.Query

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "bling_usage_records" do
    field :customer_id, :string
    field :customer_type, :string
    field :provider, :string
    field :event_name, :string
    field :quantity, :decimal
    field :idempotency_key, :string
    field :invoiced_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def record(customer, provider, event_name, quantity, opts \\ []) do
    idempotency_key = Keyword.get_lazy(opts, :identifier, &Ecto.UUID.generate/0)
    customer_type = Bling.customer_type_from_struct(customer)

    %__MODULE__{}
    |> cast(
      %{
        customer_id: to_string(customer.id),
        customer_type: customer_type,
        provider: to_string(provider),
        event_name: event_name,
        quantity: Decimal.new(to_string(quantity)),
        idempotency_key: idempotency_key
      },
      [:customer_id, :customer_type, :provider, :event_name, :quantity, :idempotency_key]
    )
    |> validate_required([:customer_id, :provider, :event_name, :quantity, :idempotency_key])
    |> unique_constraint(:idempotency_key)
    |> Bling.repo().insert(on_conflict: :nothing, conflict_target: :idempotency_key)
  end

  def unbilled_summary(customer_id, provider) do
    cid = to_string(customer_id)

    from(u in __MODULE__,
      where:
        u.customer_id == ^cid and u.provider == ^to_string(provider) and
          is_nil(u.invoiced_at),
      group_by: u.event_name,
      select: {u.event_name, sum(u.quantity)}
    )
    |> Bling.repo().all()
  end

  def mark_invoiced!(customer_id, provider) do
    cid = to_string(customer_id)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    from(u in __MODULE__,
      where:
        u.customer_id == ^cid and u.provider == ^to_string(provider) and
          is_nil(u.invoiced_at)
    )
    |> Bling.repo().update_all(set: [invoiced_at: now])
  end
end

defmodule Bling.Provider do
  @callback create_customer(customer :: struct(), creds :: map()) ::
              {:ok, String.t()} | {:error, term()}
  @callback sync_plans(creds :: map()) :: :ok | {:error, term()}
  @callback create_checkout_session(
              customer :: struct(),
              tier :: map(),
              opts :: keyword(),
              creds :: map()
            ) :: {:ok, %{url: String.t()}} | {:error, term()}
  @callback swap_subscription(
              customer :: struct(),
              sub_id :: String.t(),
              tier :: map(),
              creds :: map()
            ) :: {:ok, term()} | {:error, term()}
  @callback cancel_subscription(sub :: struct(), opts :: keyword(), creds :: map()) ::
              {:ok, map()} | {:error, term()}
  @callback cancel_subscription_now(sub :: struct(), opts :: keyword(), creds :: map()) ::
              {:ok, map()} | {:error, term()}
  @callback resume_subscription(sub :: struct(), opts :: keyword(), creds :: map()) ::
              {:ok, map()} | {:error, term()}
  @callback record_meter_event(
              customer :: struct(),
              event_name :: String.t(),
              quantity :: number(),
              opts :: keyword(),
              creds :: map()
            ) :: {:ok, term()} | {:error, term()}
  @callback billing_portal_url(customer :: struct(), return_url :: String.t(), creds :: map()) ::
              {:ok, String.t()} | {:error, term()}
  @callback create_setup_token(customer :: struct(), creds :: map()) ::
              {:ok, map()} | {:error, term()}
  @callback retrieve_intent(customer :: struct(), params :: map(), creds :: map()) ::
              {:ok, %{payment_intent: map() | nil, setup_intent: map() | nil}} | {:error, term()}
  @callback store_payment_method(
              customer :: struct(),
              payment_token :: String.t(),
              opts :: map(),
              creds :: map()
            ) :: {:ok, struct()} | {:error, term()}
  @callback bill_usage_summary(sub :: struct(), summary :: list(), creds :: map()) ::
              :ok | {:error, term()}
  @callback handle_webhook(conn :: Plug.Conn.t(), raw_body :: String.t(), creds :: map()) ::
              {:ok, map()} | {:error, term()}

  @optional_callbacks cancel_subscription: 3,
                      cancel_subscription_now: 3,
                      resume_subscription: 3

  @providers %{
    stripe: Bling.Providers.Stripe,
    braintree: Bling.Providers.Braintree,
    square: Bling.Providers.Square,
    adyen: Bling.Providers.Adyen
  }

  def active(context \\ nil) do
    resolver = Application.get_env(:bling, :provider_resolver)
    key = if resolver, do: resolver.current_provider(context), else: :braintree
    {module_for(key), credentials_for(key, resolver)}
  end

  def active_key(context \\ nil) do
    case Application.get_env(:bling, :provider_resolver) do
      nil -> :braintree
      resolver -> resolver.current_provider(context)
    end
  end

  def for_provider(provider_key) when is_binary(provider_key) do
    key =
      case Enum.find(Map.keys(@providers), &(to_string(&1) == provider_key)) do
        nil -> provider_key
        atom -> atom
      end

    resolver = Application.get_env(:bling, :provider_resolver)
    {module_for(key), credentials_for(key, resolver)}
  end

  def for_provider(provider_key) when is_atom(provider_key) do
    resolver = Application.get_env(:bling, :provider_resolver)
    {module_for(provider_key), credentials_for(provider_key, resolver)}
  end

  def module_for(key) do
    case Map.fetch(@providers, key) do
      {:ok, built_in} ->
        built_in

      :error ->
        resolver = Application.get_env(:bling, :provider_resolver)

        if resolver && function_exported?(resolver, :module_for, 1) do
          resolver.module_for(key)
        else
          raise ArgumentError, "Unknown billing provider: #{inspect(key)}"
        end
    end
  end

  defp credentials_for(key, nil), do: Application.get_env(:bling, key, []) |> Map.new()
  defp credentials_for(key, resolver), do: resolver.credentials(key)
end

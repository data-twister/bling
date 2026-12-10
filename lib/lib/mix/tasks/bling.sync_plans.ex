defmodule Mix.Tasks.Bling.SyncPlans do
  @moduledoc """
  Syncs active products and prices from the active billing provider (or `--provider`)
  into the local plans table.

  ## Usage

      mix bling.sync_plans
      mix bling.sync_plans --provider braintree
      mix bling.sync_plans --provider square
  """
  @shortdoc "Syncs active billing provider plans into the local plans table."

  use Mix.Task

  @requirements ["app.start"]

  @impl Mix.Task
  def run(args) do
    {opts, _, _} = OptionParser.parse(args, switches: [provider: :string])

    result =
      case opts[:provider] do
        p when p in ["stripe", "braintree", "square", "ayden"] ->
          {mod, creds} = Bling.Provider.for_provider(p)
          mod.sync_plans(creds)

        _ ->
          Bling.Plans.sync_all()
      end

    case result do
      :ok ->
        Mix.Shell.IO.info("Billing plans synced successfully.")

      {:error, error} ->
        Mix.raise("Failed to sync billing plans: #{inspect(error)}")
    end
  end
end

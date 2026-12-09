defmodule Bling.MixProject do
  use Mix.Project

  def project do
    [
      app: :bling,
      version: "0.6.0",
      elixir: "~> 1.14",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description: "Add recurring billing to your Phoenix application",
      package: [
        licenses: ["MIT"],
        links: %{
          "GitHub" => "https://github.com"
        },
        files: ~w(priv/static lib stubs mix.exs README.md .formatter.exs)
      ],
      docs: [
        main: "readme",
        extras: ["README.md"]
      ],
      elixirc_paths: elixirc_paths(Mix.env()),
      aliases: aliases(),
      consolidate_protocols: Mix.env() != :test
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp deps do
    [
      {:ex_doc, "~> 0.40.3"},
      {:ecto_sql, "~> 3.13"},
      {:phoenix, "~> 1.8.0"},
      {:phoenix_live_view, "~> 1.2.0"},
      {:plug, "~> 1.18"},
      {:stripity_stripe, "~> 3.3.0"},
      {:braintree, "~> 0.17"},
      {:req, "~> 0.5"},
      {:postgrex, ">= 0.0.0", only: :test},
      {:faker, "~> 0.19", only: :test},
      {:jason, "~> 1.4"}
    ]
  end

  defp aliases do
    [
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]
    ]
  end
end

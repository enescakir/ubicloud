# frozen_string_literal: true

Sequel.migration do
  change do
    create_table(:exchange_rate) do
      Date :date, primary_key: true
      Numeric :usd_to_eur, null: false

      constraint(:exchange_rate_usd_to_eur_positive) { usd_to_eur > 0 }
    end
  end
end

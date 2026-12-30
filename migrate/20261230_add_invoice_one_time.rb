# frozen_string_literal: true

Sequel.migration do
  change do
    alter_table(:invoice) do
      add_column :one_time, :boolean, null: false, default: false
    end
  end
end

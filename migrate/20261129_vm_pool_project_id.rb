# frozen_string_literal: true

Sequel.migration do
  change do
    alter_table(:vm_pool) do
      add_foreign_key :project_id, :project, type: :uuid
    end
  end
end

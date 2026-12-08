# frozen_string_literal: true

class AddSeparateComponentGroupAndNameToDependencyListExports < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :dependency_list_exports, :separate_component_group_and_name, :boolean, default: false, null: false
  end
end

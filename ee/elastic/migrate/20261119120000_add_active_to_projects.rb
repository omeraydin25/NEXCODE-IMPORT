# frozen_string_literal: true

class AddActiveToProjects < Elastic::Migration
  include ::Search::Elastic::MigrationUpdateMappingsHelper

  DOCUMENT_TYPE = Project

  private

  def new_mappings
    {
      active: {
        type: 'boolean'
      }
    }
  end
end

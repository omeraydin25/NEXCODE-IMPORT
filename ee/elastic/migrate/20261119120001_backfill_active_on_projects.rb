# frozen_string_literal: true

class BackfillActiveOnProjects < Elastic::Migration
  include ::Search::Elastic::MigrationBackfillHelper

  batched!
  batch_size 9_000
  throttle_delay 1.minute

  DOCUMENT_TYPE = Project

  private

  def field_name
    :active
  end
end

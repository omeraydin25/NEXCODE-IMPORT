# frozen_string_literal: true

module Workforce
  module Sources
    # One workforce unit as every source reports it. A source can name several managers,
    # so all of them are kept and the sync chooses one.
    # `row_number` is the position of the row in the report, starting at 1.
    class UnitRow < Data.define(:row_number, :external_id, :name, :parent_external_id, :manager_external_ids)
    end
  end
end

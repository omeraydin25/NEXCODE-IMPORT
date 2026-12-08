# frozen_string_literal: true

module Workforce
  module Sources
    # One person as every source reports it. The email is used for matching only and is never stored.
    # `row_number` is the position of the row in the report, starting at 1.
    class PersonRow < Data.define(:row_number, :external_id, :email, :unit_external_id)
    end
  end
end

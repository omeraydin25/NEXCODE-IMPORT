# frozen_string_literal: true

class TopLevelGroupValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, "must be a top level Group") if value&.subgroup?
  end
end

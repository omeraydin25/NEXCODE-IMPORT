# frozen_string_literal: true

module DataManagementHelpers
  def record_identifier(model_record)
    return model_record.id unless model_record.class.primary_key.is_a?(Array)

    Base64.urlsafe_encode64(model_record.class.primary_key
                                        .map { |field| model_record.read_attribute_before_type_cast(field) }
                                        .join(' '))
  end
end

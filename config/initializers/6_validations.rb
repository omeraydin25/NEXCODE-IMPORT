# frozen_string_literal: true

def storage_validation_error(message)
  raise "#{message}. Please fix this in your gitlab.yml before starting GitLab."
end

def validate_storages_config
  storage_validation_error('No repository storage path defined') if Gitlab.config.repositories.storages.empty?

  Gitlab.config.repositories.storages.each_key do |name|
    storage_validation_error("\"#{name}\" is not a valid storage name") unless /\A[a-zA-Z0-9\-_.]+\z/.match?(name)
  end
end

validate_storages_config

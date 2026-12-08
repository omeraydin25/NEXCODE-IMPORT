# frozen_string_literal: true

module EE
  module MergeRequestPollCachedWidgetEntity
    extend ActiveSupport::Concern

    prepended do
      expose :api_status_checks_path do |merge_request|
        presenter(merge_request).api_status_checks_path
      end
    end
  end
end

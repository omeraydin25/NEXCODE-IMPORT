# frozen_string_literal: true

module GitlabSubscriptions
  module AutoSubmitSso
    def self.url_params
      return {} unless ::Feature.enabled?(:auto_submit_sso_on_purchase_links, ::Feature.current_request)

      { auto_submit_sso: 'true' }
    end
  end
end

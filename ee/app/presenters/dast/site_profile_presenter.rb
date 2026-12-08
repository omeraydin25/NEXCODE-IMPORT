# frozen_string_literal: true

module Dast
  class SiteProfilePresenter < Gitlab::View::Presenter::Delegated
    REDACTED_PASSWORD = '••••••••'
    REDACTED_REQUEST_HEADERS = '••••••••'

    presents ::DastSiteProfile, as: :site_profile

    def password
      unless site_profile.secret_variables.any? { |variable| variable.key == ::Dast::SiteProfileSecretVariable::PASSWORD }
        return
      end

      REDACTED_PASSWORD
    end

    def request_headers
      unless site_profile.secret_variables.any? { |variable| variable.key == ::Dast::SiteProfileSecretVariable::REQUEST_HEADERS }
        return
      end

      REDACTED_REQUEST_HEADERS
    end
  end
end

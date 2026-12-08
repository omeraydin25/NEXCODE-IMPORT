# frozen_string_literal: true

module EE
  module HomepageData
    extend ::Gitlab::Utils::Override

    private

    override :homepage_app_data
    def homepage_app_data(user)
      data = super
      # Keeps the CE spec, which also runs in EE, free of the promo helper
      return data unless ::Gitlab::Saas.feature_available?(:rebased_2026_promo)

      data.merge(show_rebased_promo: helpers.show_rebased_2026_promo?.to_s)
    end
  end
end

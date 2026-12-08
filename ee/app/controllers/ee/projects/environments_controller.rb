# frozen_string_literal: true

module EE
  module Projects
    module EnvironmentsController
      extend ActiveSupport::Concern
      extend ::Gitlab::Utils::Override

      private

      override :deployments
      def deployments
        super.with_approvals
      end
    end
  end
end

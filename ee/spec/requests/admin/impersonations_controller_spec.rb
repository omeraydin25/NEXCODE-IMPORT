# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::ImpersonationsController, feature_category: :system_access do
  let(:impersonator) { create(:admin) }
  let(:user) { create(:user, :with_namespace) }

  describe "DELETE /admin/impersonation" do
    context "when impersonating", :enable_admin_mode do
      before do
        stub_config_setting(impersonation_enabled: true)
        stub_licensed_features(extended_audit_events: true)
        allow(AuditEvents::UserImpersonationEventCreateWorker).to receive(:perform_async)

        sign_in(impersonator)
        post impersonate_admin_user_path(user)
      end

      it 'enqueues a new worker' do
        freeze_time do
          expect(AuditEvents::UserImpersonationEventCreateWorker)
            .to receive(:perform_async).with(impersonator.id, user.id, anything, 'stopped', DateTime.current).once

          delete admin_impersonation_path
        end
      end
    end
  end
end

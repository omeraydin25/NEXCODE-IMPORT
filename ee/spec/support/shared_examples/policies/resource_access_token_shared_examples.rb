# frozen_string_literal: true

RSpec.shared_examples 'GitLab.com Paid plan resource access tokens' do
  let(:permissions) { %i[create_resource_access_token read_resource_access_token delete_resource_access_token] }

  context 'on SaaS', :saas do
    it { expect_allowed(*permissions) }

    context 'when personal access tokens are disabled' do
      before do
        stub_ee_application_setting(personal_access_tokens_disabled?: true)
      end

      it { expect_disallowed(*permissions) }
    end
  end
end

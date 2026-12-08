# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::Trials::Ultimate::CreationFailureComponent, :aggregate_failures, feature_category: :acquisition do
  let(:user) { build(:user) }
  let(:namespace_id) { non_existing_record_id }
  let(:params) do
    ActionController::Parameters.new(
      glm_source: 'about.gitlab.com',
      glm_content: 'trial',
      first_name: 'John',
      last_name: 'Doe',
      company_name: 'Test Company',
      phone_number: '123-456-7890',
      country: 'US',
      state: 'CA',
      namespace_id: namespace_id
    ).permit!
  end

  let(:kwargs) do
    {
      user: user,
      result: result,
      params: params,
      eligible_namespaces: []
    }
  end

  subject(:component) { render_inline(described_class.new(**kwargs)) && page }

  context 'when group creation failed' do
    let(:result) do
      ServiceResponse.error(
        message: 'Group creation failed',
        reason: GitlabSubscriptions::Trials::UltimateCreateService::NAMESPACE_CREATE_FAILED,
        payload: { namespace_id: 0 }
      )
    end

    it 'displays the title' do
      is_expected.to have_text(s_('Trial|Start your free trial'))
    end

    it 'displays the sub title' do
      is_expected.to have_text(s_('Trial|Add a few more details to activate your trial. You can change them later.'))
    end

    it 'has the javascript form selector' do
      is_expected.to have_css('#js-create-trial-form')
    end
  end

  context 'when lead creation failed' do
    let(:result) do
      ServiceResponse.error(
        message: 'Lead creation failed',
        reason: GitlabSubscriptions::Trials::UltimateCreateService::LEAD_FAILED,
        payload: { namespace_id: namespace_id }
      )
    end

    it 'displays the error title' do
      is_expected.to have_text(_('Trial registration unsuccessful'))
    end

    it 'displays the lead error content' do
      is_expected.to have_text('Lead creation failed')
    end

    it 'has the correct form action attribute' do
      form = find_by_testid('trial-form', context: component)
      expected_path = trials_path(
        step: GitlabSubscriptions::Trials::UltimateCreateService::RESUBMIT_LEAD,
        glm_source: 'about.gitlab.com',
        glm_content: 'trial'
      )

      expect(form['action']).to eq(expected_path)
    end

    it 'renders all lead failed hidden fields' do
      is_expected.to have_css("input[name='namespace_id'][value='#{namespace_id}']", visible: :hidden)
      is_expected.to have_css("input[name='first_name'][value='John']", visible: :hidden)
      is_expected.to have_css("input[name='last_name'][value='Doe']", visible: :hidden)
      is_expected.to have_css("input[name='company_name'][value='Test Company']", visible: :hidden)
      is_expected.to have_css("input[name='phone_number'][value='123-456-7890']", visible: :hidden)
      is_expected.to have_css("input[name='country'][value='US']", visible: :hidden)
      is_expected.to have_css("input[name='state'][value='CA']", visible: :hidden)
      is_expected.to have_css("input[name='namespace_id'][value='#{namespace_id}']", visible: :hidden)
    end
  end

  context 'when trial creation failed' do
    let(:result) do
      ServiceResponse.error(
        message: 'Trial creation failed',
        reason: 'some_other_reason',
        payload: { namespace_id: namespace_id }
      )
    end

    it 'displays the error title' do
      is_expected.to have_text(_('Trial registration unsuccessful'))
    end

    it 'displays the trial error content' do
      is_expected.to have_text('Trial creation failed')
    end

    it 'has the correct form action attribute' do
      form = find_by_testid('trial-form', context: component)
      expected_path = trials_path(
        step: GitlabSubscriptions::Trials::UltimateCreateService::RESUBMIT_TRIAL,
        glm_source: 'about.gitlab.com',
        glm_content: 'trial'
      )

      expect(form['action']).to eq(expected_path)
    end

    it 'renders only namespace_id hidden field' do
      is_expected.to have_css("input[name='namespace_id'][value='#{namespace_id}']", visible: :hidden)
      is_expected.to have_no_css("input[name='first_name']", visible: :hidden)
      is_expected.to have_no_css("input[name='last_name']", visible: :hidden)
    end
  end

  context 'when trial creation failed with generic error' do
    let(:result) do
      ServiceResponse.error(
        message: 'Generic trial error',
        reason: GitlabSubscriptions::Trials::ApplyTrialService::GENERIC_TRIAL_ERROR,
        payload: { namespace_id: namespace_id }
      )
    end

    it 'displays support link in error content' do
      is_expected.to have_text(_('Please reach out to'))
      is_expected.to have_link(_('GitLab Support'), href: Gitlab::Saas.customer_support_url)
      is_expected.to have_text('Generic trial error')
    end
  end

  context 'without GLM parameters' do
    let(:params) do
      ActionController::Parameters.new(
        first_name: 'Jane',
        namespace_id: namespace_id
      ).permit!
    end

    let(:result) do
      ServiceResponse.error(
        message: 'Lead creation failed',
        reason: GitlabSubscriptions::Trials::UltimateCreateService::LEAD_FAILED,
        payload: { namespace_id: namespace_id }
      )
    end

    it 'has form action without GLM parameters' do
      form = find_by_testid('trial-form', context: component)
      expected_path = trials_path(
        step: GitlabSubscriptions::Trials::UltimateCreateService::RESUBMIT_LEAD
      )

      expect(form['action']).to eq(expected_path)
    end
  end
end

# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::TerraformHelper do
  describe '#js_terraform_list_data' do
    let_it_be(:project) { create(:project) }

    let(:current_user) { project.creator }

    subject { helper.js_terraform_list_data(current_user, project) }

    it 'includes image path' do
      image_path = ActionController::Base.helpers.image_path(
        'illustrations/empty-state/empty-environment-md.svg'
      )

      expect(subject[:empty_state_image]).to eq(image_path)
    end

    it 'includes project path' do
      expect(subject[:project_path]).to eq(project.full_path)
    end

    it 'includes access token path' do
      expect(subject[:access_tokens_path]).to eq(user_settings_personal_access_tokens_path)
    end

    it 'includes username' do
      expect(subject[:username]).to eq(current_user.username)
    end

    it 'includes terraform state api url' do
      expect(subject[:terraform_api_url]).to eq("#{Settings.gitlab.url}/api/v4/projects/#{project.id}/terraform/state")
    end

    flags = %i[can_lock_terraform_state can_unlock_terraform_state can_delete_terraform_state
      can_restore_terraform_state]

    it 'allows every terraform state action for a maintainer' do
      expect(subject.values_at(*flags)).to all(be(true))
    end

    context 'when current_user is not a project member' do
      let(:current_user) { build_stubbed(:user) }

      it 'allows no terraform state action' do
        expect(subject.values_at(*flags)).to all(be(false))
      end
    end

    context 'when current_user is missing' do
      let(:current_user) { nil }

      it 'allows no terraform state action' do
        expect(subject.values_at(*flags)).to all(be(false))
      end
    end

    {
      lock_terraform_state: :can_lock_terraform_state,
      unlock_terraform_state: :can_unlock_terraform_state,
      delete_terraform_state: :can_delete_terraform_state,
      restore_terraform_state: :can_restore_terraform_state
    }.each do |permission, flag|
      context "when #{permission} is denied" do
        before do
          stub_ability(current_user, project, permission => false)
        end

        it "sets only #{flag} to false" do
          expect(subject[flag]).to be(false)
          expect(subject.values_at(*(flags - [flag]))).to all(be(true))
        end
      end
    end
  end

  describe '#show_period_in_terraform_state_name_alert?' do
    let(:project) { build_stubbed(:project) }

    context 'when user dismissed' do
      it 'returns false' do
        allow(helper).to receive(:show_period_in_terraform_state_name_alert_callout?).and_return(true)

        expect(helper.show_period_in_terraform_state_name_alert?(project)).to be(false)
      end
    end

    context 'when user has not dismissed' do
      before do
        allow(helper).to receive(:show_period_in_terraform_state_name_alert_callout?).and_return(true)
      end

      context 'and terraform state exists' do
        it 'returns true' do
          allow(project.terraform_states).to receive(:exists?).and_return(true)

          expect(helper.show_period_in_terraform_state_name_alert?(project)).to be(true)
        end
      end

      context 'and terraform state does not exist' do
        it 'returns false' do
          allow(project.terraform_states).to receive(:exists?).and_return(false)

          expect(helper.show_period_in_terraform_state_name_alert?(project)).to be(false)
        end
      end
    end
  end
end

# frozen_string_literal: true

require 'spec_helper'

RSpec.describe EE::Gitlab::GonHelper do
  let(:helper) do
    Class.new do
      include Gitlab::GonHelper

      def current_user
        nil
      end
    end.new
  end

  describe '#add_gon_variables', :request_store do
    shared_examples 'pushes frontend feature flag' do |flag_name|
      it "pushes #{flag_name} feature flag" do
        allow(helper).to receive(:push_frontend_feature_flag)

        helper.add_gon_variables

        expect(helper).to have_received(:push_frontend_feature_flag)
                            .with(flag_name, helper.current_user)
      end
    end

    let(:gon) { Gon }
    let(:gon_variables) { Gon.all_variables }

    before do
      RequestStore.store[:gon] = Gon::Request.new({})
      allow(helper).to receive_messages(gon: gon, push_to_gon_attributes: nil, current_user: create(:user))
    end

    it 'includes ee exclusive settings' do
      helper.add_gon_variables

      expect(gon_variables).to include('roadmap_epics_limit' => 1000)
    end

    it 'exposes whether the Knowledge Graph service is configured' do
      stub_config(knowledge_graph: { 'enabled' => true })

      helper.add_gon_variables

      expect(gon_variables).to include('orbit_available' => true)
    end

    it 'adds AI gon attributes' do
      ai_chat = {
        total_model_token: ::Llm::ExplainCodeService::TOTAL_MODEL_TOKEN_LIMIT,
        max_response_token: ::Llm::ExplainCodeService::MAX_RESPONSE_TOKENS,
        input_content_limit: ::Llm::ExplainCodeService::INPUT_CONTENT_LIMIT
      }
      helper.add_gon_variables

      expect(helper).to have_received(:push_to_gon_attributes).with('ai', 'chat', ai_chat)
    end

    it 'does not set variables through Gon.method_missing' do
      allow(Gitlab).to receive(:com?).and_return(true)

      expect(Gon).not_to receive(:method_missing)

      helper.add_gon_variables

      expect(gon_variables).to include('roadmap_epics_limit', 'subscriptions_url', 'is_gitlab_team_member')
      expect(gon_variables.keys).to all(be_a(String))
    end

    context 'when not on GitLab.com' do
      before do
        allow(Gitlab).to receive(:com?).and_return(false)
      end

      it_behaves_like 'pushes frontend feature flag', :advanced_context_resolver
      it_behaves_like 'pushes frontend feature flag', :duo_chat_clarification_question_tool
      it_behaves_like 'pushes frontend feature flag', :new_model_selection
      it_behaves_like 'pushes frontend feature flag', :duo_chat_effort_selection
      it_behaves_like 'pushes frontend feature flag', :duo_chat_redesign
      it_behaves_like 'pushes frontend feature flag', :session_details_enhancements
      it_behaves_like 'pushes frontend feature flag', :commit_agent_sessions

      it 'includes url to CustomersDot' do
        helper.add_gon_variables

        expect(gon_variables).to include('subscriptions_url' => ::Gitlab::Routing.url_helpers.subscription_portal_url)
      end
    end

    context 'when GitLab.com' do
      before do
        allow(Gitlab).to receive(:com?).and_return(true)
      end

      it_behaves_like 'pushes frontend feature flag', :advanced_context_resolver
      it_behaves_like 'pushes frontend feature flag', :duo_chat_clarification_question_tool
      it_behaves_like 'pushes frontend feature flag', :new_model_selection
      it_behaves_like 'pushes frontend feature flag', :duo_chat_effort_selection
      it_behaves_like 'pushes frontend feature flag', :duo_chat_redesign
      it_behaves_like 'pushes frontend feature flag', :session_details_enhancements
      it_behaves_like 'pushes frontend feature flag', :commit_agent_sessions

      it 'includes CustomersDot variables' do
        helper.add_gon_variables

        expect(gon_variables).to include('subscriptions_url' => ::Gitlab::Routing.url_helpers.subscription_portal_url)
        expect(gon_variables).to include('subscriptions_legacy_sign_in_url' => ::Gitlab::Routing.url_helpers.subscription_portal_legacy_sign_in_url)
        expect(gon_variables).to include('billing_accounts_url' => ::Gitlab::Routing.url_helpers.subscription_portal_billing_accounts_url)
      end

      describe 'gon.is_gitlab_team_member' do
        it 'is true when current_user is in the gitlab-com group' do
          allow(::Gitlab::Com).to receive(:gitlab_com_group_member?).with(helper.current_user).and_return(true)

          helper.add_gon_variables

          expect(gon_variables).to include('is_gitlab_team_member' => true)
        end

        it 'is false when current_user is not in the gitlab-com group' do
          allow(::Gitlab::Com).to receive(:gitlab_com_group_member?).with(helper.current_user).and_return(false)

          helper.add_gon_variables

          expect(gon_variables).to include('is_gitlab_team_member' => false)
        end

        it 'is false when current_user is not signed in' do
          allow(helper).to receive(:current_user).and_return(nil)

          helper.add_gon_variables

          expect(gon_variables).to include('is_gitlab_team_member' => false)
        end
      end
    end
  end

  describe '#push_orbit_availability', feature_category: :knowledge_graph do
    let(:gon) { double('gon') }

    before do
      allow(helper).to receive(:gon).and_return(gon)
    end

    it 'is true when the Knowledge Graph service is configured' do
      stub_config(knowledge_graph: { 'enabled' => true })

      expect(gon).to receive(:set_variable).with('orbit_available', true)

      helper.push_orbit_availability
    end

    it 'is false when the Knowledge Graph service is not configured' do
      stub_config(knowledge_graph: { 'enabled' => false })

      expect(gon).to receive(:set_variable).with('orbit_available', false)

      helper.push_orbit_availability
    end
  end

  describe '#push_frontend_feature_flags', feature_category: :duo_chat do
    before do
      allow(helper).to receive(:push_frontend_feature_flag)
    end

    it 'pushes the mfe_duo_chat_poc flag' do
      helper.push_frontend_feature_flags

      expect(helper).to have_received(:push_frontend_feature_flag)
                          .with(:mfe_duo_chat_poc, helper.current_user)
    end

    context 'when the arcade SaaS feature is available' do
      before do
        stub_saas_features(arcade: true)
      end

      it 'pushes the arcade flag' do
        helper.push_frontend_feature_flags

        expect(helper).to have_received(:push_frontend_feature_flag).with(:arcade, helper.current_user)
      end
    end

    context 'when the arcade SaaS feature is not available' do
      before do
        stub_saas_features(arcade: false)
      end

      it 'does not push the arcade flag' do
        helper.push_frontend_feature_flags

        expect(helper).not_to have_received(:push_frontend_feature_flag).with(:arcade, anything)
      end
    end
  end

  describe '#push_licensed_feature' do
    let_it_be(:feature) { GitlabSubscriptions::Features::ALL_FEATURES.first }

    shared_examples 'sets the licensed features flag' do
      it 'pushes the licensed feature flag to the frontend' do
        gon = class_double(Gon)
        stub_licensed_features(feature => true)

        allow(helper)
          .to receive(:gon)
          .and_return(gon)

        expect(gon)
          .to receive(:push)
          .with({ licensed_features: { feature.to_s.camelize(:lower) => true } }, true)

        subject
      end
    end

    context 'when no obj is given' do
      subject { helper.push_licensed_feature(feature) }

      before do
        expect(License).to receive(:feature_available?).with(feature)
      end

      it_behaves_like 'sets the licensed features flag'

      context 'with feature from registration features' do
        let(:feature) { :password_complexity }

        before do
          stub_licensed_features(feature => false)
          stub_application_setting(usage_ping_features_enabled: true)
        end

        it_behaves_like 'sets the licensed features flag'
      end
    end

    context 'when obj is given' do
      let(:project) { create(:project) }

      subject { helper.push_licensed_feature(feature, project) }

      before do
        expect(project).to receive(:feature_available?).with(feature).and_call_original
      end

      it_behaves_like 'sets the licensed features flag'
    end
  end

  describe '#push_saas_feature' do
    let_it_be(:feature) { ::Gitlab::Saas::FEATURES.first }

    it 'pushes the SaaS feature to the frontend' do
      gon = class_double(Gon)
      stub_saas_features(feature => true)

      allow(helper)
        .to receive(:gon)
        .and_return(gon)

      expect(gon)
        .to receive(:push)
        .with({ saas_features: { feature.to_s.camelize(:lower) => true } }, true)

      helper.push_saas_feature(feature)
    end
  end

  describe '#push_dedicated_feature' do
    let_it_be(:feature) { ::Gitlab::Dedicated::FEATURES.first }

    it 'pushes the Dedicated feature to the frontend' do
      gon = class_double(Gon)
      allow(::Gitlab::Dedicated).to receive(:feature_available?).with(feature).and_return(true)

      allow(helper)
        .to receive(:gon)
        .and_return(gon)

      expect(gon)
        .to receive(:push)
        .with({ dedicated_features: { feature.to_s.camelize(:lower) => true } }, true)

      helper.push_dedicated_feature(feature)
    end
  end
end

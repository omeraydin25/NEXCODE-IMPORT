# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ai::SoftwareFactory, feature_category: :dap_triggers do
  describe '.available?' do
    let_it_be_with_reload(:group) { create(:group) }
    let_it_be_with_reload(:project) { create(:project, group: group) }

    subject(:available) { described_class.available?(container) }

    before do
      stub_licensed_features(ai_catalog: true)
    end

    context 'with a project' do
      let(:container) { project }

      it { is_expected.to be(true) }

      context 'when dap_software_factory is disabled' do
        before do
          stub_feature_flags(dap_software_factory: false)
        end

        it { is_expected.to be(false) }
      end

      context 'when Duo features are turned off for the project' do
        before do
          project.project_setting.update!(duo_features_enabled: false)
        end

        it { is_expected.to be(false) }
      end

      context 'when the Duo setting of the project reads nil' do
        before do
          allow(project).to receive(:duo_features_enabled).and_return(nil)
        end

        it { is_expected.to be(false) }
      end

      context 'when the AI Catalog is not licensed' do
        before do
          stub_licensed_features(ai_catalog: false)
        end

        it { is_expected.to be(false) }
      end
    end

    context 'with a project in a personal namespace' do
      let_it_be(:container) { create(:project) }

      it { is_expected.to be(false) }
    end

    context 'with a group' do
      let(:container) { group }

      before do
        group.namespace_settings.update!(duo_features_enabled: true)
      end

      it { is_expected.to be(true) }

      context 'when Duo features are turned off for the group' do
        before do
          group.namespace_settings.update!(duo_features_enabled: false)
        end

        it { is_expected.to be(false) }
      end
    end
  end
end

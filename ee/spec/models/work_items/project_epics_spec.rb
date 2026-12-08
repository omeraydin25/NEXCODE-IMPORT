# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::ProjectEpics, feature_category: :portfolio_management do
  using RSpec::Parameterized::TableSyntax

  describe '.enabled_for?' do
    context 'with a group' do
      let_it_be(:root_group) { create(:group) }
      let_it_be(:sub_group) { create(:group, parent: root_group) }

      where(:license, :feature_flag_actor, :result) do
        false | false | false
        false | ref(:root_group) | false
        false | ref(:sub_group) | false
        true | false | false
        true | ref(:root_group) | true
        true | ref(:sub_group) | true
      end

      with_them do
        it 'returns the right value' do
          stub_licensed_features(epics: license)
          stub_feature_flags(project_work_item_epics: feature_flag_actor)

          expect(described_class.enabled_for?(sub_group)).to be(result)
        end
      end
    end

    context 'with a project' do
      let_it_be(:project) { create(:project) }
      let_it_be(:project_in_group) { create(:project, :in_group) }
      let_it_be(:group) { project_in_group.group }

      where(:license, :feature_flag_actor, :object, :result) do
        false | false | ref(:project) | false
        false | ref(:project) | ref(:project) | false
        false | ref(:group) | ref(:project_in_group) | false
        true | false | ref(:project) | false
        true | ref(:project) | ref(:project) | true
        true | ref(:group) | ref(:project_in_group) | true
      end

      with_them do
        it 'returns the right value' do
          stub_licensed_features(epics: license)
          stub_feature_flags(project_work_item_epics: feature_flag_actor)

          expect(described_class.enabled_for?(object)).to be(result)
        end
      end
    end

    context 'with a container that is neither a project nor a group' do
      let_it_be(:user_namespace) { create(:user_namespace) }

      it 'returns false' do
        stub_licensed_features(epics: true)
        stub_feature_flags(project_work_item_epics: true)

        expect(described_class.enabled_for?(user_namespace)).to be(false)
      end
    end
  end
end

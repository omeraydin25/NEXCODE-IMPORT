# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequestPollCachedWidgetEntity, feature_category: :merge_trains do
  using RSpec::Parameterized::TableSyntax

  let_it_be_with_refind(:project) { create(:project, :repository) }
  let_it_be(:user) { create(:user) }
  let_it_be(:target_branch) { 'feature' }

  let(:request) { double('request', current_user: user, project: project) }

  subject(:entity) { described_class.new(merge_request, request: request).as_json }

  describe 'squash fields' do
    let_it_be_with_refind(:merge_request) do
      create(
        :merge_request,
        source_project: project,
        target_project: project,
        target_branch: target_branch,
        title: 'MR title',
        description: 'MR description'
      )
    end

    context 'when branch rule squash option is defined for target branch' do
      let_it_be(:protected_branch) { create(:protected_branch, name: target_branch, project: project) }
      let_it_be_with_reload(:branch_rule_squash_option) do
        create(:branch_rule_squash_option, project: project, protected_branch: protected_branch)
      end

      where(:project_squash_option, :squash_option, :value, :default, :readonly) do
        'default_off' | 'always'      | true  | true  | true
        'default_on'  | 'never'       | false | false | true
        'never'       | 'default_on'  | false | true  | false
        'always'      | 'default_off' | false | false | false
      end

      with_them do
        before do
          project.project_setting.update!(squash_option: project_squash_option)
          branch_rule_squash_option.update!(squash_option: squash_option)
        end

        it 'the key reflects the project squash option value' do
          expect(entity[:squash_on_merge]).to eq(value)
          expect(entity[:squash_enabled_by_default]).to eq(default)
          expect(entity[:squash_readonly]).to eq(readonly)
        end
      end
    end

    context 'when no branch rule squash option exists' do
      where(:project_squash_option, :value, :default, :readonly) do
        'always'      | true  | true  | true
        'never'       | false | false | true
        'default_on'  | false | true  | false
        'default_off' | false | false | false
      end

      with_them do
        before do
          project.project_setting.update!(squash_option: project_squash_option)
        end

        it 'the key reflects the project squash option value' do
          expect(entity[:squash_on_merge]).to eq(value)
          expect(entity[:squash_enabled_by_default]).to eq(default)
          expect(entity[:squash_readonly]).to eq(readonly)
        end
      end
    end
  end
end

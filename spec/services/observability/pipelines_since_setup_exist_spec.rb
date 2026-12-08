# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Observability::PipelinesSinceSetupExist, feature_category: :observability do
  let_it_be(:group, freeze: true) { create(:group) }
  let_it_be(:project, freeze: true) { create(:project, group: group) }
  let_it_be(:o11y_setting, freeze: true) do
    create(:observability_group_o11y_setting, group: group, created_at: 2.days.ago)
  end

  subject(:result) { described_class.new(group, o11y_setting).execute }

  context 'when group has no observability setting' do
    let_it_be(:group_without_setting) { create(:group) }

    it { expect(described_class.new(group_without_setting, nil).execute).to be(false) }
  end

  context "when a subgroup is covered by its parent's setting" do
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:subgroup_project) { create(:project, group: subgroup) }

    subject(:result) { described_class.new(subgroup, o11y_setting).execute }

    it "is true for a subgroup pipeline finished after the parent's setup" do
      create(:ci_pipeline, :success, project: subgroup_project, finished_at: 1.day.ago)

      expect(result).to be(true)
    end

    it "is false for a subgroup pipeline created before the parent's setup" do
      create(:ci_pipeline, :success, project: subgroup_project, created_at: 3.days.ago, finished_at: 1.day.ago)

      expect(result).to be(false)
    end

    it 'ignores pipelines in parent projects outside the subgroup' do
      create(:ci_pipeline, :success, project: project, finished_at: 1.day.ago)

      expect(result).to be(false)
    end
  end

  context 'when group has no projects' do
    let_it_be(:empty_group) { create(:group) }
    let(:group) { empty_group }
    let(:o11y_setting) { create(:observability_group_o11y_setting, group: empty_group, created_at: 2.days.ago) }

    it { is_expected.to be(false) }
  end

  context 'when group has projects but no matching pipelines' do
    it { is_expected.to be(false) }
  end

  context 'when matching pipelines exist' do
    before do
      create(:ci_pipeline, :success, project: project, finished_at: 1.day.ago)
    end

    it { is_expected.to be(true) }
  end

  context 'when pipeline started before setup but finished after' do
    before do
      create(:ci_pipeline, :success,
        project: project,
        created_at: 3.days.ago,
        finished_at: 1.day.ago
      )
    end

    it { is_expected.to be(false) }
  end

  context 'when pipeline finished before setup' do
    before do
      create(:ci_pipeline, :success, project: project, finished_at: 3.days.ago)
    end

    it { is_expected.to be(false) }
  end

  context 'when pipeline has canceled status' do
    before do
      create(:ci_pipeline, :canceled, project: project, finished_at: 1.day.ago)
    end

    it { is_expected.to be(false) }
  end

  context 'when pipeline source is not a CI source' do
    before do
      create(
        :ci_pipeline, :success,
        source: :ondemand_dast_scan,
        project: project,
        finished_at: 1.day.ago
      )
    end

    it { is_expected.to be(false) }
  end

  context 'with a personal (user) namespace' do
    let_it_be(:user_namespace) { create(:namespace) }
    let_it_be(:personal_project) { create(:project, namespace: user_namespace) }
    let_it_be(:personal_setting) do
      create(:observability_group_o11y_setting, group: user_namespace, created_at: 2.days.ago)
    end

    subject(:result) { described_class.new(user_namespace, personal_setting).execute }

    context 'when no matching pipelines exist' do
      it { is_expected.to be(false) }
    end

    context 'when matching pipelines exist' do
      before do
        create(:ci_pipeline, :success, project: personal_project, finished_at: 1.day.ago)
      end

      it { is_expected.to be(true) }
    end

    context 'when namespace has no projects' do
      let_it_be(:empty_namespace) { create(:namespace) }

      let_it_be(:empty_setting) do
        create(:observability_group_o11y_setting, group: empty_namespace, created_at: 2.days.ago)
      end

      it { expect(described_class.new(empty_namespace, empty_setting).execute).to be(false) }
    end
  end
end

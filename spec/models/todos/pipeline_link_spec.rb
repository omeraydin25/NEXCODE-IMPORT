# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Todos::PipelineLink, feature_category: :notifications do
  describe 'associations' do
    it { is_expected.to belong_to(:todo).inverse_of(:pipeline_link).required }
    it { is_expected.to belong_to(:project).required }
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:pipeline_id) }
  end

  it 'is keyed by the to-do item' do
    link = create(:todo_pipeline_link)

    expect(described_class.find(link.todo_id)).to eq(link)
  end

  context 'with loose foreign key on todo_pipeline_links.pipeline_id' do
    it_behaves_like 'cleanup by a loose foreign key' do
      let_it_be(:parent) { create(:ci_pipeline) }
      let_it_be(:model) { create(:todo_pipeline_link, pipeline: parent) }
    end
  end

  context 'with loose foreign key on todo_pipeline_links.project_id' do
    it_behaves_like 'cleanup by a loose foreign key' do
      # Not the to-do's own project: deleting that cascades through todos and
      # removes the link before the loose foreign key gets to it.
      let_it_be(:parent) { create(:project) }
      let_it_be(:model) { create(:todo_pipeline_link, project: parent) }
    end
  end
end

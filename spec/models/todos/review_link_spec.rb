# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Todos::ReviewLink, feature_category: :notifications do
  describe 'associations' do
    it { is_expected.to belong_to(:todo).inverse_of(:review_link).required }
    it { is_expected.to belong_to(:project).required }
    it { is_expected.to belong_to(:review).required }
  end

  describe '.for_review' do
    it 'returns the links of the given review' do
      link = create(:todo_review_link)
      create(:todo_review_link)

      expect(described_class.for_review(link.review)).to contain_exactly(link)
    end
  end

  describe '.with_todo_action' do
    it 'returns the links whose to-do item has the given action' do
      approved = create(:todo_review_link, todo: create(:todo, :review_approved))
      create(:todo_review_link)

      expect(described_class.with_todo_action(Todo::REVIEW_APPROVED)).to contain_exactly(approved)
    end
  end

  it 'is keyed by the to-do item' do
    link = create(:todo_review_link)

    expect(described_class.find(link.todo_id)).to eq(link)
  end
end

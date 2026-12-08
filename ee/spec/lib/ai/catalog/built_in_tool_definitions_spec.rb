# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Ai::Catalog::BuiltInToolDefinitions, feature_category: :ai_catalog_curation do
  # Tools removed from the catalog. Their IDs and names must never be reused,
  # because persisted agent tool lists may still reference them.
  let(:retired_tools) do
    {
      87 => "post_duo_code_review" # https://gitlab.com/gitlab-org/gitlab/-/work_items/604613
    }
  end

  let(:dummy_class) do
    Class.new do
      include Ai::Catalog::BuiltInToolDefinitions
    end
  end

  describe 'module inclusion' do
    it 'extends ActiveSupport::Concern' do
      expect(described_class).to be_a(ActiveSupport::Concern)
    end

    it 'can be included in other classes' do
      expect { dummy_class.new }.not_to raise_error
    end
  end

  describe 'ITEMS constant' do
    let(:items) { described_class::ITEMS }

    it 'is an array' do
      expect(items).to be_an(Array)
    end

    it 'is not empty' do
      expect(items).not_to be_empty
    end

    it 'keeps descriptions concise for tooltips' do
      expect(items.pluck(:description).map(&:length)).to all(be <= Ai::Catalog::ToolDescription::MAX_LENGTH)
    end

    describe 'item structure' do
      it 'has required keys for each item' do
        expect(items).to all(include(:id, :name, :title, :description))
      end

      it 'has unique IDs' do
        ids = items.pluck(:id)
        expect(ids.uniq.size).to eq(ids.size)
      end

      it 'has unique names' do
        names = items.pluck(:name)
        expect(names.uniq.size).to eq(names.size)
      end

      it 'has sequential IDs starting from 1, skipping retired IDs' do
        retired_ids = retired_tools.keys

        ids = items.pluck(:id).sort
        expect(ids).to eq((1..(items.size + retired_ids.size)).to_a - retired_ids)
      end

      it 'does not reuse retired tool IDs' do
        ids = items.pluck(:id)

        expect(ids & retired_tools.keys).to be_empty
      end

      it 'does not re-add retired tool names' do
        names = items.pluck(:name)

        expect(names & retired_tools.values).to be_empty
      end
    end

    describe 'data validation' do
      it 'has non-empty strings for all required fields' do
        items.each do |item|
          expect(item[:id]).to be_a(Integer).and be_present
          expect(item[:name]).to be_a(String).and be_present
          expect(item[:title]).to be_a(String).and be_present
          expect(item[:description]).to be_a(String).and be_present
        end
      end

      it 'has positive integer IDs' do
        items.each do |item|
          expect(item[:id]).to be_a(Integer).and be_positive
        end
      end
    end
  end
end

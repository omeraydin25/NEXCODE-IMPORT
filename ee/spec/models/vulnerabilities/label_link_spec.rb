# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::LabelLink, feature_category: :vulnerability_management do
  describe 'associations' do
    it { is_expected.to belong_to(:vulnerability).inverse_of(:label_links).required }
    it { is_expected.to belong_to(:label).required }
    it { is_expected.to belong_to(:project).required }
  end

  describe 'validations' do
    subject { create(:vulnerability_label_link) }

    it { is_expected.to validate_uniqueness_of(:label_id).scoped_to(:vulnerability_id) }
  end

  describe 'project_id' do
    let_it_be(:vulnerability) { create(:vulnerability) }
    let_it_be(:other_project) { create(:project) }

    subject(:label_link) { build(:vulnerability_label_link, vulnerability: vulnerability, project_id: nil) }

    it { is_expected.to populate_sharding_key(:project_id).with(vulnerability.project_id) }

    context 'when it is set to a different project' do
      subject(:label_link) { build(:vulnerability_label_link, vulnerability: vulnerability, project: other_project) }

      it 'is invalid' do
        expect(label_link).to be_invalid
        expect(label_link.errors[:project_id]).to include('must match the vulnerability project')
      end
    end
  end

  describe 'primary key' do
    let_it_be(:vulnerability) { create(:vulnerability) }
    let_it_be(:other_vulnerability) { create(:vulnerability, project: vulnerability.project) }
    let_it_be(:label) { create(:label, project: vulnerability.project) }
    let_it_be(:other_label) { create(:label, project: vulnerability.project) }

    let!(:label_link) { create(:vulnerability_label_link, vulnerability: vulnerability, label: label) }
    let!(:same_vulnerability_link) do
      create(:vulnerability_label_link, vulnerability: vulnerability, label: other_label)
    end

    let!(:same_label_link) { create(:vulnerability_label_link, vulnerability: other_vulnerability, label: label) }

    it 'is the vulnerability and label pair' do
      expect(described_class.primary_key).to eq(%w[vulnerability_id label_id])
      expect(label_link.id).to eq([vulnerability.id, label.id])
    end

    it 'rejects a duplicate pair in the database' do
      duplicate = build(:vulnerability_label_link,
        vulnerability: vulnerability, label: label, project: vulnerability.project)

      expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'reloads the record by the pair' do
      described_class.where(vulnerability_id: vulnerability.id, label_id: label.id).update_all(created_at: 1.day.ago)

      expect { label_link.reload }.to change { label_link.created_at }
    end

    %i[destroy delete].each do |method|
      it "removes only the record's row with #{method}" do
        label_link.public_send(method)

        expect(described_class.all).to contain_exactly(same_vulnerability_link, same_label_link)
      end
    end
  end

  context 'with loose foreign key on vulnerability_label_links.project_id' do
    it_behaves_like 'cleanup by a loose foreign key' do
      let_it_be(:parent) { create(:project) }
      let_it_be(:model) do
        create(:vulnerability_label_link, vulnerability: create(:vulnerability, project: parent))
      end
    end
  end
end

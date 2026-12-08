# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::DataStore::Transaction, feature_category: :software_composition_analysis do
  let(:data_store) { Class.new { include PackageMetadata::DataStore::Transaction }.new }

  describe '#pm_transaction' do
    it 'opens the transaction on the PMDB base model' do
      expect(PackageMetadata::ApplicationRecord).to receive(:transaction).and_call_original

      data_store.pm_transaction { create(:pm_package) }
    end

    it 'commits the writes in the block' do
      expect { data_store.pm_transaction { create(:pm_package) } }
        .to change { PackageMetadata::Package.count }.by(1)
    end

    it 'rolls back earlier writes in the block when a later one fails' do
      expect do
        data_store.pm_transaction do
          PackageMetadata::Package.create!(purl_type: :npm, name: 'left-pad')
          PackageMetadata::Package.create!(purl_type: :npm, name: 'left-pad')
        end
      end.to raise_error(ActiveRecord::RecordNotUnique)
        .and not_change { PackageMetadata::Package.count }
    end

    it 'returns the result of the block' do
      expect(data_store.pm_transaction { :written }).to eq(:written)
    end
  end
end

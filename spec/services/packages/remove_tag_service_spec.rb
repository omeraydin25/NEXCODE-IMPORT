# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Packages::RemoveTagService, feature_category: :package_registry do
  let!(:package_tag) { create(:packages_tag) }

  describe '#execute' do
    subject(:execute) { described_class.new(package_tag).execute }

    context 'with existing tag' do
      it { expect { execute }.to change { Packages::Tag.count }.by(-1) }
    end

    context 'with nil' do
      subject(:service) { described_class.new(nil) }

      it { expect { service }.to raise_error(ArgumentError) }
    end
  end
end

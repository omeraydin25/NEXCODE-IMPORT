# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecretsManagement::BaseDeprovisionService, feature_category: :secrets_management do
  let(:dummy_class) { Class.new(described_class) }
  let(:service) { dummy_class.new(nil, nil) }

  %i[lease_key_prefix entity_path find_secrets_manager delete_rotation_infos payload_key].each do |method|
    describe "##{method}" do
      it 'raises NotImplementedError' do
        expect { service.send(method) }.to raise_error(NotImplementedError)
      end
    end
  end
end

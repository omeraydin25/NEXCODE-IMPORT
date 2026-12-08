# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::PackagesBaseResolver, feature_category: :package_registry do
  include GraphqlHelpers

  let(:args) do
    {
      sort: :created_desc,
      package_name: nil,
      package_type: nil,
      package_version: nil,
      status: nil,
      include_versionless: false
    }
  end

  describe '#resolve' do
    subject(:resolve_packages) do
      resolve(described_class, args: args, arg_style: :internal)
    end

    it 'throws an error' do
      expect { resolve_packages }.to raise_error(Gitlab::AbstractMethodError)
    end
  end
end

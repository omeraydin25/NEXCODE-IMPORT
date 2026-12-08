# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Analytics::AnalyticsType, feature_category: :value_stream_management do
  describe 'fine-grained token authorization' do
    # Analytics skips its own token check as child_authorizes, so each field checks the token
    # with a granular directive (its own, its resolver's or one from granular_authorization_opts),
    # or returns an object type without one, which a fine-grained token is denied.
    it 'checks a fine-grained token on every field' do
      unchecked_fields = described_class.fields.values.reject do |field|
        granular_directive?(field) || denies_fine_grained_tokens?(field.type.unwrap)
      end

      expect(unchecked_fields.map(&:graphql_name)).to be_empty
    end

    def granular_directive?(member)
      member.directives.any?(::Directives::Authz::GranularScope)
    end

    def denies_fine_grained_tokens?(type)
      type.kind.object? && !granular_directive?(type)
    end
  end
end

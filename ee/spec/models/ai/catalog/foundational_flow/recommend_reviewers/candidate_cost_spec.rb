# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::FoundationalFlow::RecommendReviewers::CandidateCost, feature_category: :code_review_workflow do
  describe '.for' do
    using RSpec::Parameterized::TableSyntax

    where(:pending_reviews, :recent_reviews, :busy, :local_time, :cost) do
      0 | 0 | false | nil     | 4.0
      3 | 0 | false | nil     | 10.0
      0 | 4 | false | nil     | 6.0
      1 | 2 | false | '09:30' | 7.0
      0 | 0 | true  | nil     | 14.0
      0 | 0 | false | '07:59' | 5.0
      0 | 0 | false | '18:00' | 5.0
      0 | 0 | false | '08:00' | 4.0
      0 | 0 | false | '17:59' | 4.0
      0 | 1 | true  | '23:00' | 15.5
    end

    with_them do
      it 'adds the load, the reviewer cost and the penalties' do
        expect(
          described_class.for(pending_reviews: pending_reviews, recent_reviews: recent_reviews, busy: busy,
            local_time: local_time)
        ).to eq(cost)
      end
    end
  end
end

# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Workforce::Sources::Base, feature_category: :value_stream_management do
  subject(:source) { described_class.new }

  %i[probe people workforce_units].each do |method|
    it "requires a source to implement ##{method}" do
      expect { source.public_send(method) }.to raise_error(Gitlab::AbstractMethodError)
    end
  end

  it 'groups the errors of a source under one class' do
    expect([
      described_class::AuthenticationError, described_class::UnreachableError,
      described_class::InvalidResponseError, described_class::ResponseTooLargeError,
      described_class::MissingColumnsError, described_class::EmptyReportError
    ]).to all(be < described_class::Error)
  end

  describe described_class::EmptyReportError do
    subject(:error) { described_class.new(:people) }

    it 'names the report', :aggregate_failures do
      expect(error.report).to eq(:people)
      expect(error.message).to eq('The people report returned no rows')
    end
  end

  describe described_class::MissingColumnsError do
    subject(:error) { described_class.new(:people, %w[Worker_ID Work_Email]) }

    it 'names the report and the columns', :aggregate_failures do
      expect(error.report).to eq(:people)
      expect(error.columns).to eq(%w[Worker_ID Work_Email])
      expect(error.message).to eq('The people report is missing these columns: Worker_ID, Work_Email')
    end
  end
end

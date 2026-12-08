# frozen_string_literal: true

require 'spec_helper'

RSpec.describe VsCode::Settings, feature_category: :web_ide do
  describe '.weak_etag' do
    it 'formats the uuid as a quoted weak entity tag' do
      expect(described_class.weak_etag('abc-123')).to eq('W/"abc-123"')
    end
  end
end

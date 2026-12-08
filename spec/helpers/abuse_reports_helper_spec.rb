# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AbuseReportsHelper, feature_category: :insider_threat do
  describe '#valid_image_mimetypes' do
    subject(:valid_image_mimetypes) { helper.valid_image_mimetypes }

    it 'returns the image mimetypes as a comma-separated list ending in "or"' do
      expected_types = 'image/png, image/jpg, image/jpeg, image/gif, image/bmp, ' \
        'image/tiff, image/ico, image/webp or image/avif'

      is_expected.to eq(expected_types)
    end
  end
end

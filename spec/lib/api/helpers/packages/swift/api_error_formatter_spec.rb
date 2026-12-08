# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::API::Helpers::Packages::Swift::ApiErrorFormatter, feature_category: :package_registry do
  let(:object) { klass.new }
  let(:klass) do
    Class.new do
      include ::API::Helpers
      include ::API::Helpers::Packages::Swift::ApiErrorFormatter
    end
  end

  before do
    allow(object).to receive_messages(env: {}, header: {}, content_type: nil)
    allow(object).to receive(:error!).and_raise(Grape::Exceptions::Base.new(status: 500))
  end

  describe '#render_structured_api_error!' do
    let(:hash) { { 'message' => 'package not found' } }

    it 'copies the message into detail and keeps the original envelope' do
      expect(object).to receive(:error!).with(
        { 'message' => 'package not found', 'detail' => 'package not found' }, 404, {}
      )

      expect { object.render_structured_api_error!(hash, 404) }
        .to raise_error(Grape::Exceptions::Base)
    end

    it 'sets the problem content type and the registry version' do
      expect { object.render_structured_api_error!(hash, 404) }
        .to raise_error(Grape::Exceptions::Base)

      expect(object).to have_received(:content_type).with('application/problem+json')
      expect(object).to have_received(:header).with('Content-Version', '1')
    end

    # Unlike the Maven and Conan formatters, this one is not gated on a status
    # range or a feature flag, because section 3.3 admits no exceptions.
    it 'formats an authentication error the same way' do
      expect(object).to receive(:error!).with(
        { 'message' => '401 Unauthorized', 'detail' => '401 Unauthorized' }, 401, {}
      )

      expect { object.render_structured_api_error!({ 'message' => '401 Unauthorized' }, 401) }
        .to raise_error(Grape::Exceptions::Base)
    end
  end
end

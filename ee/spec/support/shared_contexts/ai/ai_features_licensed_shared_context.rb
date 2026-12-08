# frozen_string_literal: true

RSpec.shared_context 'with AI features licensed' do
  before do
    allow(::GitlabSubscriptions::Features).to receive(:features).and_wrap_original do |method, **kwargs|
      method.call(**kwargs) + %i[ai_features ai_chat]
    end
  end
end

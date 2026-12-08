# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::UserMemory::SaveUserMemoryService, :delete, feature_category: :mcp_server do
  let!(:user) { create(:user) }
  let!(:group) { create(:group, :private, developers: user) }

  before do
    stub_saas_features(gitlab_com_subscriptions: true)
  end

  def version_of(content)
    Digest::SHA256.hexdigest(content.to_s)
  end

  def save_concurrently(version, contents)
    calls = contents.map do |content|
      current_user = User.find(user.id)
      service = described_class.new(name: 'save_user_memory')
      access_token = build_stubbed(:personal_access_token, user: current_user)
      service.set_cred(current_user: current_user, access_token: access_token)
      # Widens the window between reading the stored version and writing.
      allow(service).to receive(:memory_version).and_wrap_original do |method, *args|
        method.call(*args).tap { sleep 0.5 }
      end

      [service, content]
    end

    calls.map do |service, content|
      Thread.new do
        ApplicationRecord.connection_pool.with_connection do
          service.execute(params: {
            name: 'save_user_memory',
            arguments: { group_id: group.full_path, content: content, version: version }
          })
        end
      end
    end.map(&:value)
  end

  def stored_content
    Ai::NamespaceUserMemory.find_by(user: user, namespace: group).content
  end

  it 'accepts only one of two saves made from the same read', :aggregate_failures do
    create(:namespace_ai_user_memory, user: user, namespace: group, content: 'Base')

    saved = save_concurrently(version_of('Base'), ['Base, then A', 'Base, then B']).reject { |r| r[:isError] }

    expect(saved.size).to eq(1)
    expect(stored_content).to eq(saved.first[:structuredContent][:content])
  end

  it 'accepts only one of two first saves', :aggregate_failures do
    saved = save_concurrently(version_of(''), ['Only A', 'Only B']).reject { |r| r[:isError] }

    expect(saved.size).to eq(1)
    expect(stored_content).to eq(saved.first[:structuredContent][:content])
  end
end

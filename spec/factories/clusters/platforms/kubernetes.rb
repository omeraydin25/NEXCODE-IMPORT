# frozen_string_literal: true

FactoryBot.define do
  factory :cluster_platform_kubernetes, class: 'Clusters::Platforms::Kubernetes' do
    association :cluster, platform_type: :kubernetes, provider_type: :user
    namespace { nil }
    api_url { 'https://kubernetes.example.com' }
    token { 'a' * 40 }

    trait :configured do
      api_url { 'https://kubernetes.example.com' }
      username { 'xxxxxx' }
      password { 'xxxxxx' }
      ca_cert { File.read(Rails.root.join('spec/fixtures/clusters/sample_cert.pem')) }
    end

    trait :rbac_disabled do
      authorization_type { :abac }
    end
  end
end

# frozen_string_literal: true

require_relative "lib/gitlab/utils/version"

Gem::Specification.new do |spec|
  spec.name = "gitlab-utils"
  spec.version = Gitlab::Utils::Version::VERSION
  spec.authors = ["group::tenant scale"]
  spec.email = ["engineering@gitlab.com"]

  spec.summary = "GitLab common helper methods"
  spec.description = "A set of useful helpers methods to perform various conversions and checks."
  spec.homepage = "https://gitlab.com/gitlab-org/gitlab/-/tree/master/gems/gitlab-utils"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*.rb"]
  spec.require_paths = ["lib"]

  spec.add_dependency "actionview", ">= 6.1.7.2"
  spec.add_dependency "activesupport", ">= 6.1.7.2"
  spec.add_dependency "addressable", "~> 2.8"
  spec.add_dependency "batch-loader", "~> 2.0"
  spec.add_dependency "bigdecimal", "~> 3.2"
  spec.add_dependency "nokogiri", "~> 1.0"
  spec.add_dependency "oj", "~> 3.17", ">= 3.17.3"
  spec.add_dependency "rake", "~> 13.0"
  spec.add_dependency "re2", "~> 2.15"
  spec.add_dependency "toml-rb", "~> 4.1"
  spec.add_dependency "yajl-ruby", "~> 1.4"

  spec.add_development_dependency 'base64', '~> 0.2.0'
  spec.add_development_dependency 'benchmark', '~> 0.4.0'
  spec.add_development_dependency "factory_bot_rails", "~> 6.2.0"
  spec.add_development_dependency "gitlab-styles", "~> 15.0"
  spec.add_development_dependency 'mutex_m', '~> 0.3'
  spec.add_development_dependency "rspec", "~> 3.12"
  spec.add_development_dependency "rspec-benchmark", "~> 0.6.0"
  spec.add_development_dependency "rspec-parameterized", "~> 1.0"
  spec.add_development_dependency "rspec-rails", "~> 6.0.1"
end

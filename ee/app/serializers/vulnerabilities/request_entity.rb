# frozen_string_literal: true

class Vulnerabilities::RequestEntity < Grape::Entity
  expose :headers, documentation: { type: 'Hash', is_array: true }
  expose :method
  expose :url
  expose :body
end

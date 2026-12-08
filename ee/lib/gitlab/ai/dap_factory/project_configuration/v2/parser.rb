# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      class ProjectConfiguration
        module V2
          module Parser
            SCHEMA = 2
            ITEM_SCHEMA_VERSION = 1

            class << self
              def parse(content, data)
                Reader.new(content, data).read
              end

              def dump(configuration)
                Serializer.dump(configuration)
              end

              def load(definition)
                Serializer.load(definition)
              end
            end
          end
        end
      end
    end
  end
end

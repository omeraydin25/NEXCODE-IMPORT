# frozen_string_literal: true

module Gitlab
  module CycleAnalytics
    module Summary
      module Defaults
        def identifier
          self.class.name.demodulize.underscore.to_sym
        end

        def title
          raise NotImplementedError, "Expected #{self.class.name} to implement title"
        end

        def value
          raise NotImplementedError, "Expected #{self.class.name} to implement value"
        end

        def links
          []
        end
      end
    end
  end
end

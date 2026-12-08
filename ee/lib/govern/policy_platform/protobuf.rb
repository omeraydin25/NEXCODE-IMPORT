# frozen_string_literal: true

require 'google/protobuf/well_known_types'

module Govern
  module PolicyPlatform
    # Converts between protobuf enum symbols and the lowercase strings Rails
    # uses (`:MODE_WARN` <-> `'warn'`).
    module Protobuf
      UNSPECIFIED = 'UNSPECIFIED'

      class << self
        def enum(value, prefix)
          :"#{prefix}#{value.presence&.to_s&.upcase || UNSPECIFIED}"
        end

        # @note Returns nil for the UNSPECIFIED value.
        # @raise [EngineError] for a value this client's stubs do not know, which protobuf
        #   hands over as an Integer and which would otherwise read as no known value
        def wire(value, prefix)
          raise EngineError, "unknown #{prefix}* enum value #{value.inspect}" unless value.is_a?(Symbol)

          name = value.to_s.delete_prefix(prefix)
          name.downcase unless name == UNSPECIFIED
        end

        def time(timestamp)
          timestamp&.to_time
        end
      end
    end
  end
end

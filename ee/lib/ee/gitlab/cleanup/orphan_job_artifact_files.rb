# frozen_string_literal: true

module EE
  module Gitlab
    module Cleanup
      module OrphanJobArtifactFiles
        extend ::Gitlab::Utils::Override

        attr_accessor :total_geo_registries

        def initialize(**kwargs)
          super

          @total_geo_registries = 0
        end

        override :run!
        def run!
          super

          log_info("... and delete #{total_geo_registries} Geo registry records.") if ::Gitlab::Geo.secondary?
        end

        override :update_stats!
        def update_stats!(batch)
          super

          self.total_geo_registries += batch.geo_registries_count if ::Gitlab::Geo.secondary?
        end
      end
    end
  end
end

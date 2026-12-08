# frozen_string_literal: true

module Geo
  module SystemCheck
    class DatabaseReplicationEnabledCheck < ::SystemCheck::BaseCheck
      set_name 'Database replication enabled?'
      set_skip_reason 'not a secondary node'

      def skip?
        !Gitlab::Geo.secondary?
      end

      def check?
        geo_health_check.replication_enabled?
      end

      def show_error
        replication = geo_health_check.replication
        try_fixing_it(replication.fix_hints)

        for_more_information(replication.help_page_url) if replication.help_page_url
      end

      private

      def geo_health_check
        @geo_health_check ||= Gitlab::Geo::HealthCheck.new
      end
    end
  end
end

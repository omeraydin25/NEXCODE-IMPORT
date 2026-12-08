# frozen_string_literal: true

Gitlab::StackProf.install if Gitlab::Utils.to_boolean(ENV['STACKPROF_ENABLED'].to_s)

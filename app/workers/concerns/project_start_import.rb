# frozen_string_literal: true

# Used in EE by mirroring
module ProjectStartImport
  def start(import_state)
    return true if import_state.started? && import_state.jid == jid

    import_state.start
  end
end

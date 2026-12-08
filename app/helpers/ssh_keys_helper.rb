# frozen_string_literal: true

module SshKeysHelper
  # Listed explicitly so the output doesn't change with FIPS mode.
  SSH_KEY_FIXED_SIZE_TYPES = %i[ed25519 ecdsa_sk ed25519_sk].freeze

  def ssh_key_delete_modal_data(key, path)
    title = _('Delete Key')

    {
      path: path,
      method: 'delete',
      testid: 'delete-ssh-key-button',
      title: title,
      aria_label: title,
      modal_attributes: {
        'data-testid': 'ssh-key-delete-modal',
        title: _('Are you sure you want to delete this SSH key?'),
        message: format(_('This action cannot be undone, and will permanently delete the %{key} SSH key'),
          key: key.title),
        okVariant: 'danger',
        okTitle: _('Delete')
      },
      toggle: 'tooltip',
      placement: 'top'
    }
  end

  def ssh_key_revoke_modal_data(key, path)
    title = _('Revoke Key')

    {
      path: path,
      method: 'delete',
      title: title,
      aria_label: title,
      modal_attributes: {
        title: _('Are you sure you want to revoke this SSH key?'),
        message: format(_('This action cannot be undone, and will permanently delete the %{key} SSH key. All commits ' \
          'signed using this SSH key will be marked as unverified.'), key: key.title),
        okVariant: 'danger',
        okTitle: _('Revoke')
      },
      toggle: 'tooltip',
      placement: 'top'
    }
  end

  def ssh_key_allowed_algorithms
    allowed_algorithms = Gitlab::CurrentSettings.allowed_key_types.flat_map do |type|
      tech = Gitlab::SSHPublicKey.technology(type)
      restriction = Gitlab::CurrentSettings.key_restriction_for(type)

      if restriction > 0 && tech.supported_sizes.length == tech.supported_algorithms.length
        tech.supported_sizes.zip(tech.supported_algorithms)
            .select { |size, _| size >= restriction }
            .map(&:last)
      else
        tech.supported_algorithms
      end
    end

    quoted_allowed_algorithms = allowed_algorithms.map { |name| "'#{name}'" }

    Gitlab::Sentence.to_exclusive_sentence(quoted_allowed_algorithms)
  end

  def ssh_key_type_and_size(key)
    public_key = key.public_key
    type = public_key.type
    return _('Unknown') if type.nil?

    bits = public_key.bits unless SSH_KEY_FIXED_SIZE_TYPES.include?(type)
    [type.to_s.upcase, bits.presence].compact.join(' ')
  end
end

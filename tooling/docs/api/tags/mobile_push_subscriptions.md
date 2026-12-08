---
name: Mobile push subscriptions
external_docs: https://docs.gitlab.com/api/mobile_push_subscriptions/
---
Use this API to register mobile devices to receive push notifications for the authenticated user's
[to-do items](../../../../doc/user/todos.md). Every push notification corresponds to a to-do item.

Delivery can be limited to working hours with the `mobile_push_working_hours_*` user preferences.
To-dos created outside the working hours are not sent individually. One summary notification is sent
to every registered device when the working hours begin.

For a subscription with a content key, the push payload's `gitlab` object is
`{"version": 1, "type": "todo", "content": {"alg": "A256GCM", "v": 2, "iat": <unix seconds>, "ciphertext": "<base64>"}}`.
`ciphertext` is the strict base64 encoding of the 12-byte nonce, the AES-256-GCM ciphertext, and the
16-byte tag, sealed with the additional authenticated data
`"gitlab-mobile-push/2\n<device token, lowercase hex>\n<iat>"`. The plaintext is a JSON object with
`title`, `subtitle`, `body`, `thread_id`, and the `gitlab` object a `full` payload carries. The device
refuses an envelope whose `iat` is older than 3900 seconds.

The content is encrypted between the GitLab instance and the device. The instance holds the plaintext
and the device's key, so this is not end-to-end encryption:

- Protected: Apple Push Notification service, any relay between the instance and the device, and
  device-side logs of the push payload. None of them see to-do content.
- Not protected: the GitLab instance itself. Anyone with the database and its Active Record
  encryption secrets can recover every stored `content_key` and decrypt any captured payload.
- No forward secrecy: a device uses one key until it is replaced, so a leaked key opens every payload
  sealed under it.

A device replaces its key whenever a registration answers `content_key` as `missing`. The instance
answers `missing` when no key is stored and when the stored key is older than 90 days. A key older
than 90 days still encrypts pushes until the device replaces it. Re-sending a stored key does not
renew it.

To force every device, or one user's devices, to register a new key, for example after the
instance's encryption secrets were exposed, administrators run the
`gitlab:mobile_push:clear_content_keys` Rake task, with an optional username. Until a device registers
again, its notifications use the `full` or `id_only` payload.

Pushes sealed under the previous key can still be in flight for up to 3900 seconds after a rotation.
The device keeps its previous key for that long and tries it when the current key does not open an
envelope. After that, an envelope sealed under the previous key shows the generic alert.

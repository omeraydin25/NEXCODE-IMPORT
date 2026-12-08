export function extractServerMessage(error) {
  const message = error.response?.data?.message;

  if (typeof message === 'string' && message) return message;
  if (typeof message?.error === 'string' && message.error) return message.error;
  return null;
}

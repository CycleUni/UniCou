/**
 * Passkeys (SDD §22.16): register one, and pass the per-session second step the admin API asks for. The browser's
 * WebAuthn ceremony runs through @simplewebauthn/browser; the server keeps the challenges.
 */
import { startAuthentication, startRegistration } from '@simplewebauthn/browser';
import { api } from './api';

export interface Passkey {
  id: string;
  name: string;
  created_at: number;
  last_used_at: number | null;
}

export async function registerPasskey(name: string): Promise<void> {
  const { challenge_id, options } = await api<{ challenge_id: string; options: Parameters<typeof startRegistration>[0]['optionsJSON'] }>(
    'POST',
    '/me/passkeys/register/options',
  );
  const response = await startRegistration({ optionsJSON: options });
  await api('POST', '/me/passkeys/register/verify', { challenge_id, response, name });
}

/** Ask for the passkey once; true when this sign-in session has passed it. */
export async function passSecondFactor(): Promise<boolean> {
  try {
    const { challenge_id, options } = await api<{ challenge_id: string; options: Parameters<typeof startAuthentication>[0]['optionsJSON'] }>(
      'POST',
      '/me/second-factor/options',
    );
    const response = await startAuthentication({ optionsJSON: options });
    await api('POST', '/me/second-factor/verify', { challenge_id, response });
    return true;
  } catch {
    return false;
  }
}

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
  /** UniAuth's passkeys only. */
  device_type?: string;
  backed_up?: boolean;
}

/**
 * Related Origin Requests: may this page use a passkey whose RP ID belongs to another site (cycleuni.com)? Browsers
 * without getClientCapabilities (or that answer anything but `relatedOrigins: true`) cannot, and then passkeys can
 * only be added in the account center.
 */
export async function supportsRelatedOrigins(): Promise<boolean> {
  try {
    const credential = (globalThis as { PublicKeyCredential?: { getClientCapabilities?: () => Promise<{ relatedOrigins?: boolean }> } })
      .PublicKeyCredential;
    if (typeof credential?.getClientCapabilities !== 'function') return false;
    return (await credential.getClientCapabilities.call(credential))?.relatedOrigins === true;
  } catch {
    return false;
  }
}

export const renamePasskey = (id: string, name: string) => api('PATCH', `/me/passkeys/${encodeURIComponent(id)}`, { name });

export async function registerPasskey(name: string): Promise<void> {
  const { challenge_id, options } = await api<{ challenge_id: string; options: Parameters<typeof startRegistration>[0]['optionsJSON'] }>(
    'POST',
    '/me/passkeys/register/options',
  );
  const response = await startRegistration({ optionsJSON: options });
  await api('POST', '/me/passkeys/register/verify', { challenge_id, response, name });
}

let passing: Promise<boolean> | null = null;

/**
 * Ask for the passkey once; true when this sign-in session has passed it. Calls arriving together (a page's own request
 * and the menu's pending count) share one ceremony: the browser refuses a second WebAuthn prompt while one is open.
 */
export function passSecondFactor(): Promise<boolean> {
  passing ??= askSecondFactor().finally(() => {
    passing = null;
  });
  return passing;
}

async function askSecondFactor(): Promise<boolean> {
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

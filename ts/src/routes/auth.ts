// SPDX-License-Identifier: GPL-3.0

import { api } from '../shim/api';
import { getListbyType } from '../../vendor/malsync/src/_provider/listFactory';
import * as definitions from '../../vendor/malsync/src/_provider/definitions';

const authUrls: Record<string, string> = {
  anilist: 'https://anilist.co/api/v2/oauth/authorize?client_id=1487&response_type=token',
  mal: 'https://malsync.moe/mal/oauth',
  kitsu: 'https://kitsu.app/404?mal-sync=authentication',
  simkl: 'https://simkl.com/oauth/authorize?response_type=code&client_id=c898d1d7e4f1760f6c8cc94d95f7b92e&redirect_uri=https://simkl.com/apps/chrome/mal-sync/connected/',
  shikimori: 'https://shikimori.one/oauth/authorize?client_id=z3NJ84kK9iy5NU6SnhdCDB38rr4-jFIJ67bMIUDzdoo&redirect_uri=https%3A%2F%2Fmalsync.moe%2Fshikimori%2Foauth&response_type=code&scope=user_rates',
  mangabaka: 'https://malsync.moe/mangabaka/oauth',
};

export function handleAuthGetUrl(params: Record<string, unknown>): Record<string, unknown> {
  const provider = params.provider as string;
  const url = authUrls[provider];
  if (!url) throw new Error(`Unknown provider: ${provider}`);
  return { url };
}

/// The sync mode each service signs in to.
const providerModes: Record<string, string> = {
  anilist: 'ANILIST',
  mal: 'MAL',
  kitsu: 'KITSU',
  simkl: 'SIMKL',
  shikimori: 'SHIKI',
  mangabaka: 'MANGABAKA',
};

export function handleAuthExchange(params: Record<string, unknown>): Record<string, unknown> {
  const provider = params.provider as string;
  const token = params.token as string;
  const refreshToken = params.refreshToken as string;

  // Signing in is what chooses the service, because it is the moment the user
  // says which account they are on. Nothing else changes it.
  if (providerModes[provider]) api.settings.set('syncMode', providerModes[provider]);

  // Store tokens in settings
  switch (provider) {
    case 'anilist':
      api.settings.set('anilistToken', token);
      break;
    case 'mal':
      api.settings.set('malToken', token);
      if (refreshToken) api.settings.set('malRefresh', refreshToken);
      break;
    case 'kitsu':
      api.settings.set('kitsuToken', token);
      break;
    case 'simkl':
      api.settings.set('simklToken', token);
      break;
    case 'shikimori':
      api.settings.set('shikiToken', { access_token: token, refresh_token: refreshToken || '' });
      break;
    case 'mangabaka':
      api.settings.set('mangabakaToken', token);
      if (refreshToken) api.settings.set('mangabakaRefresh', refreshToken);
      break;
    default:
      throw new Error(`Unknown provider: ${provider}`);
  }

  return { provider, status: 'ok' };
}

export function handleAuthRefresh(params: Record<string, unknown>): Record<string, unknown> {
  const provider = params.provider as string;
  const refreshToken = params.refreshToken as string;
  return { provider, refreshToken, status: 'not_implemented' };
}

/// Signing out lives on each of malsync's list classes, and the factory's union
/// return type does not name it.
interface Deauthable {
  deauth(): void | Promise<unknown>;
}

/// The original's sign out: the settings screen calls a provider's own
/// `deauth()`, which clears that provider's keys and nothing else - the sync
/// mode stays, and no entry, list or cache is touched.
///
/// The provider may be named, so each service's own sign-in can be forgotten
/// while the others stay signed in. Without a name it is the service the app is
/// set to, as before. A service the engine does not know is refused; one with no
/// sign-in still answers, because there is simply nothing to clear.
export async function handleAuthLogout(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const requested = params.provider as string | undefined;
  if (requested && !providerModes[requested]) throw new Error(`Unknown provider: ${requested}`);

  const active = api.settings.get('syncMode') as string;
  // MyAnimeList's two modes share its token, so either one names it.
  const selected =
    active === 'MALAPI'
      ? 'mal'
      : Object.keys(providerModes).find(provider => providerModes[provider] === active);
  const provider = requested || selected;
  // Not a service with a sign-in (local list, nothing chosen): nothing to forget.
  if (!provider) return { provider: null, status: 'ok' };

  // The engine's own sign-out for that service, built without fetching any list.
  const list = getListbyType(providerModes[provider], [
    definitions.status.All,
    'anime',
  ]) as unknown as Deauthable;
  await list.deauth();
  return { provider, status: 'ok' };
}

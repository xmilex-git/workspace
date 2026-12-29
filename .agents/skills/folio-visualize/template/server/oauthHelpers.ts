import crypto from 'node:crypto';

const STATE_TTL_MS = 10 * 60 * 1000; // 10 minutes
const MAX_PENDING_STATES = 1000;
const SESSION_TTL_MS = 7 * 24 * 60 * 60 * 1000; // 7 days
const MAX_SESSIONS = 5000;

export type OAuthProvider = 'github' | 'jira';

export interface GitHubSessionAuth {
  accessToken: string;
  login: string;
  name: string;
  avatarUrl: string;
}

export interface JiraSiteResource {
  id: string;
  name: string;
  url: string;
}

export interface JiraSessionAuth {
  accessToken: string;
  refreshToken?: string;
  tokenExpiresAt?: number;
  cloudId: string;
  siteName: string;
  siteUrl: string;
  userName: string;
  avatarUrl?: string;
  sites: JiraSiteResource[];
}

export interface UserSession {
  id: string;
  github?: GitHubSessionAuth;
  jira?: JiraSessionAuth;
  publicGithubHandle?: string;
  syncIntervalSec: number;
  lastPayloadHash?: string;
  lastSyncAt?: number;
  expiresAt: number;
}

interface PendingStateEntry {
  nonceHash: string;
  provider: OAuthProvider;
  expiresAt: number;
}

const globalStore = globalThis as typeof globalThis & {
  __folioOAuthPendingStates?: Map<string, PendingStateEntry>;
  __folioOAuthSessions?: Map<string, UserSession>;
};

const pendingStates = (globalStore.__folioOAuthPendingStates ??= new Map());
const sessions = (globalStore.__folioOAuthSessions ??= new Map());

export const STATE_COOKIE_NAME = 'oauth_state_nonce';
export const SESSION_COOKIE_NAME = 'oauth_session';

export function getAppUrl(): string {
  const raw = process.env['APP_URL'] || 'http://localhost:3000';
  return raw.replace(/\/+$/, '');
}

export function getExpectedOrigin(): string {
  return new URL(getAppUrl()).origin;
}

export function isAllowedRequestOrigin(originHeader: string | undefined): boolean {
  if (!originHeader) return false;
  return originHeader === getExpectedOrigin();
}

export function getRedirectUri(callbackPath: string): string {
  return `${getAppUrl()}${callbackPath}`;
}

export function sanitizeHttpsUrl(raw: string | undefined | null): string | null {
  if (!raw || typeof raw !== 'string') return null;
  try {
    const parsed = new URL(raw);
    if (parsed.protocol === 'https:') {
      return parsed.toString();
    }
    return null;
  } catch {
    return null;
  }
}

export function isValidGithubHandle(handle: string): boolean {
  return /^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,37}[a-zA-Z0-9])?$/.test(handle);
}

function sha256Hex(value: string): string {
  return crypto.createHash('sha256').update(value, 'utf8').digest('hex');
}

export function createOAuthState(provider: OAuthProvider): { state: string; nonce: string } {
  const now = Date.now();
  for (const [key, entry] of pendingStates.entries()) {
    if (entry.expiresAt <= now) pendingStates.delete(key);
  }
  while (pendingStates.size >= MAX_PENDING_STATES) {
    const oldestKey = pendingStates.keys().next().value;
    if (!oldestKey) break;
    pendingStates.delete(oldestKey);
  }
  const state = crypto.randomBytes(32).toString('hex');
  const nonce = crypto.randomBytes(32).toString('hex');
  pendingStates.set(state, {
    nonceHash: sha256Hex(nonce),
    provider,
    expiresAt: now + STATE_TTL_MS,
  });
  return { state, nonce };
}

export function consumeOAuthState(
  incomingState: string | undefined,
  cookieNonce: string | undefined,
  expectedProvider: OAuthProvider,
): boolean {
  if (!incomingState || !cookieNonce) return false;
  const entry = pendingStates.get(incomingState);
  if (!entry) return false;
  pendingStates.delete(incomingState); // Single-use
  if (entry.expiresAt <= Date.now()) return false;
  if (entry.provider !== expectedProvider) return false;

  const expectedBuf = Buffer.from(entry.nonceHash, 'utf8');
  const actualBuf = Buffer.from(sha256Hex(cookieNonce), 'utf8');
  return (
    expectedBuf.length === actualBuf.length &&
    crypto.timingSafeEqual(expectedBuf, actualBuf)
  );
}

function pruneSessions(): void {
  const now = Date.now();
  for (const [key, entry] of sessions.entries()) {
    if (entry.expiresAt <= now) sessions.delete(key);
  }
  while (sessions.size >= MAX_SESSIONS) {
    const oldestKey = sessions.keys().next().value;
    if (!oldestKey) break;
    sessions.delete(oldestKey);
  }
}

export function getSession(sessionId: string | undefined): UserSession | null {
  if (!sessionId) return null;
  const entry = sessions.get(sessionId);
  if (!entry) return null;
  if (entry.expiresAt <= Date.now()) {
    sessions.delete(sessionId);
    return null;
  }
  return entry;
}

export function getOrCreateSession(existingSessionId: string | undefined): UserSession {
  const existing = getSession(existingSessionId);
  if (existing) {
    existing.expiresAt = Date.now() + SESSION_TTL_MS;
    return existing;
  }
  pruneSessions();
  const id = crypto.randomBytes(32).toString('hex');
  const created: UserSession = {
    id,
    syncIntervalSec: 60,
    expiresAt: Date.now() + SESSION_TTL_MS,
  };
  sessions.set(id, created);
  return created;
}

export function listActiveSessions(): UserSession[] {
  pruneSessions();
  return Array.from(sessions.values());
}

export function deleteSession(sessionId: string | undefined): void {
  if (sessionId) sessions.delete(sessionId);
}

export function renderOAuthCallbackHtml(
  success: boolean,
  provider: OAuthProvider,
  errorMessage?: string,
): string {
  const payload = success
    ? { type: 'OAUTH_AUTH_SUCCESS', provider }
    : { type: 'OAUTH_AUTH_ERROR', provider, error: errorMessage || 'Authentication failed' };
  const safeJson = JSON.stringify(payload).replace(/</g, '\\u003c');
  const statusText = success
    ? '연동이 완료되었습니다. 이 창은 자동으로 닫힙니다.'
    : '인증에 실패했습니다. 창을 닫고 다시 시도해 주세요.';

  return `<!doctype html>
<html lang="ko">
  <head><meta charset="utf-8" /><title>OAuth Callback</title></head>
  <body style="font-family:system-ui,sans-serif;padding:24px;color:#121116;background:#F4F3F8;">
    <script>
      (function () {
        var msg = ${safeJson};
        if (window.opener) {
          window.opener.postMessage(msg, window.location.origin);
          window.close();
        } else {
          window.location.href = '/';
        }
      })();
    </script>
    <p>${statusText}</p>
  </body>
</html>`;
}

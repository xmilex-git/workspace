import crypto from 'node:crypto';
import path from 'node:path';
import express, { type Request, type Response } from 'express';
import cookieParser from 'cookie-parser';
import { createServer as createViteServer } from 'vite';
import {
  SESSION_COOKIE_NAME,
  STATE_COOKIE_NAME,
  consumeOAuthState,
  createOAuthState,
  deleteSession,
  getAppUrl,
  getOrCreateSession,
  getRedirectUri,
  getSession,
  isAllowedRequestOrigin,
  isValidGithubHandle,
  renderOAuthCallbackHtml,
  sanitizeHttpsUrl,
  type JiraSiteResource,
} from './server/oauthHelpers.ts';
import { aggregateDashboardForSession } from './server/dataAggregator.ts';
import {
  registerSseClient,
  syncSessionAndBroadcast,
  triggerWebhookRefresh,
  unregisterSseClient,
} from './server/liveHub.ts';

const GITHUB_AUTHORIZE_URL = 'https://github.com/login/oauth/authorize';
const GITHUB_TOKEN_URL = 'https://github.com/login/oauth/access_token';
const GITHUB_SCOPE = 'read:user repo read:org';

const JIRA_AUTHORIZE_URL = 'https://auth.atlassian.com/authorize';
const JIRA_TOKEN_URL = 'https://auth.atlassian.com/oauth/token';
const JIRA_SCOPE = 'read:jira-work read:jira-user read:me offline_access';

const app = express();
// CRITICAL: AI Studio Nginx terminates TLS and forwards X-Forwarded-Proto: https.
app.set('trust proxy', 1);

// Capture raw body for webhook HMAC verification before JSON parsing
app.use(
  express.json({
    limit: '1mb',
    verify: (req, _res, buf) => {
      (req as Request & { rawBody?: Buffer }).rawBody = buf;
    },
  }),
);
app.use(cookieParser());

const BASE_COOKIE_OPTIONS = {
  httpOnly: true,
  secure: true,              // Required with SameSite=None
  sameSite: 'none' as const, // Required inside the AI Studio preview iframe
  path: '/',
};

const STATE_COOKIE_BASE = {
  httpOnly: true,
  secure: true,
  sameSite: 'none' as const,
  path: '/auth/callback',
};

function requireAllowedOrigin(req: Request, res: Response): boolean {
  if (!isAllowedRequestOrigin(req.headers.origin)) {
    res.status(403).json({ error: 'Forbidden origin' });
    return false;
  }
  return true;
}

// ============================================================================
// 1. OAuth 2.0 Routes — GitHub
// ============================================================================

app.get('/api/auth/github/url', (_req, res) => {
  const clientId = process.env['GITHUB_CLIENT_ID'];
  if (!clientId) {
    res.status(400).json({
      error: 'GITHUB_CLIENT_ID가 Settings > Secrets에 설정되지 않았습니다.',
      missingEnv: true,
    });
    return;
  }

  const { state, nonce } = createOAuthState('github');
  res.cookie(STATE_COOKIE_NAME, nonce, {
    ...STATE_COOKIE_BASE,
    maxAge: 10 * 60 * 1000,
  });

  const params = new URLSearchParams({
    client_id: clientId,
    redirect_uri: getRedirectUri('/auth/callback/github'),
    scope: GITHUB_SCOPE,
    state,
  });

  res.json({ url: `${GITHUB_AUTHORIZE_URL}?${params.toString()}` });
});

app.get(['/auth/callback/github', '/auth/callback/github/'], async (req, res) => {
  const error = typeof req.query['error'] === 'string' ? req.query['error'] : undefined;
  const code = typeof req.query['code'] === 'string' ? req.query['code'] : undefined;
  const state = typeof req.query['state'] === 'string' ? req.query['state'] : undefined;
  const stateNonce = req.cookies?.[STATE_COOKIE_NAME] as string | undefined;

  res.clearCookie(STATE_COOKIE_NAME, STATE_COOKIE_BASE);

  if (error || !code || !consumeOAuthState(state, stateNonce, 'github')) {
    res
      .status(400)
      .type('html')
      .send(renderOAuthCallbackHtml(false, 'github', error || 'Invalid OAuth state'));
    return;
  }

  try {
    const tokenResp = await fetch(GITHUB_TOKEN_URL, {
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        client_id: process.env['GITHUB_CLIENT_ID'] || '',
        client_secret: process.env['GITHUB_CLIENT_SECRET'] || '',
        code,
        redirect_uri: getRedirectUri('/auth/callback/github'),
      }),
    });

    const tokenData = (await tokenResp.json()) as {
      access_token?: string;
      error?: string;
      error_description?: string;
    };
    if (!tokenResp.ok || !tokenData.access_token) {
      throw new Error(tokenData.error_description || tokenData.error || 'GitHub token exchange failed');
    }

    const userResp = await fetch('https://api.github.com/user', {
      headers: {
        Authorization: `Bearer ${tokenData.access_token}`,
        Accept: 'application/vnd.github+json',
        'User-Agent': 'Folio-Engineering-Pulse/1.0',
      },
    });
    if (!userResp.ok) {
      throw new Error('Failed to fetch GitHub user profile');
    }
    const profile = (await userResp.json()) as {
      login?: string;
      name?: string;
      avatar_url?: string;
    };

    const existingSid = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
    const session = getOrCreateSession(existingSid);
    session.github = {
      accessToken: tokenData.access_token,
      login: profile.login || 'github-user',
      name: profile.name || profile.login || 'GitHub User',
      avatarUrl: sanitizeHttpsUrl(profile.avatar_url) || '',
    };

    res.cookie(SESSION_COOKIE_NAME, session.id, {
      ...BASE_COOKIE_OPTIONS,
      maxAge: 7 * 24 * 60 * 60 * 1000,
    });
    res.type('html').send(renderOAuthCallbackHtml(true, 'github'));
  } catch (err) {
    console.error('GitHub OAuth callback error:', err instanceof Error ? err.message : 'unknown');
    res
      .status(500)
      .type('html')
      .send(renderOAuthCallbackHtml(false, 'github', 'GitHub token exchange failed'));
  }
});

// ============================================================================
// 2. OAuth 2.0 Routes — Atlassian Jira Cloud (3LO)
// ============================================================================

app.get('/api/auth/jira/url', (_req, res) => {
  const clientId = process.env['JIRA_CLIENT_ID'];
  if (!clientId) {
    res.status(400).json({
      error: 'JIRA_CLIENT_ID가 Settings > Secrets에 설정되지 않았습니다.',
      missingEnv: true,
    });
    return;
  }

  const { state, nonce } = createOAuthState('jira');
  res.cookie(STATE_COOKIE_NAME, nonce, {
    ...STATE_COOKIE_BASE,
    maxAge: 10 * 60 * 1000,
  });

  const params = new URLSearchParams({
    audience: 'api.atlassian.com',
    client_id: clientId,
    scope: JIRA_SCOPE,
    redirect_uri: getRedirectUri('/auth/callback/jira'),
    state,
    response_type: 'code',
    prompt: 'consent',
  });

  res.json({ url: `${JIRA_AUTHORIZE_URL}?${params.toString()}` });
});

app.get(['/auth/callback/jira', '/auth/callback/jira/'], async (req, res) => {
  const error = typeof req.query['error'] === 'string' ? req.query['error'] : undefined;
  const code = typeof req.query['code'] === 'string' ? req.query['code'] : undefined;
  const state = typeof req.query['state'] === 'string' ? req.query['state'] : undefined;
  const stateNonce = req.cookies?.[STATE_COOKIE_NAME] as string | undefined;

  res.clearCookie(STATE_COOKIE_NAME, STATE_COOKIE_BASE);

  if (error || !code || !consumeOAuthState(state, stateNonce, 'jira')) {
    res
      .status(400)
      .type('html')
      .send(renderOAuthCallbackHtml(false, 'jira', error || 'Invalid OAuth state'));
    return;
  }

  try {
    const tokenResp = await fetch(JIRA_TOKEN_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        grant_type: 'authorization_code',
        client_id: process.env['JIRA_CLIENT_ID'] || '',
        client_secret: process.env['JIRA_CLIENT_SECRET'] || '',
        code,
        redirect_uri: getRedirectUri('/auth/callback/jira'),
      }),
    });

    const tokenData = (await tokenResp.json()) as {
      access_token?: string;
      refresh_token?: string;
      expires_in?: number;
      error?: string;
    };
    if (!tokenResp.ok || !tokenData.access_token) {
      throw new Error(tokenData.error || 'Jira token exchange failed');
    }

    const [resourcesResp, meResp] = await Promise.all([
      fetch('https://api.atlassian.com/oauth/token/accessible-resources', {
        headers: {
          Authorization: `Bearer ${tokenData.access_token}`,
          Accept: 'application/json',
        },
      }),
      fetch('https://api.atlassian.com/me', {
        headers: {
          Authorization: `Bearer ${tokenData.access_token}`,
          Accept: 'application/json',
        },
      }),
    ]);

    const rawResources = resourcesResp.ok
      ? ((await resourcesResp.json()) as Array<{ id?: string; name?: string; url?: string }>)
      : [];
    const sites: JiraSiteResource[] = rawResources
      .filter((r) => Boolean(r.id && r.name))
      .map((r) => ({
        id: String(r.id),
        name: String(r.name),
        url: sanitizeHttpsUrl(r.url) || '',
      }));

    if (sites.length === 0) {
      throw new Error('No accessible Jira Cloud sites found for this account');
    }

    const meData = meResp.ok
      ? ((await meResp.json()) as { name?: string; picture?: string })
      : {};

    const existingSid = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
    const session = getOrCreateSession(existingSid);
    session.jira = {
      accessToken: tokenData.access_token,
      refreshToken: tokenData.refresh_token,
      tokenExpiresAt: tokenData.expires_in ? Date.now() + tokenData.expires_in * 1000 : undefined,
      cloudId: sites[0].id,
      siteName: sites[0].name,
      siteUrl: sites[0].url,
      userName: meData.name || 'Jira User',
      avatarUrl: sanitizeHttpsUrl(meData.picture) || undefined,
      sites,
    };

    res.cookie(SESSION_COOKIE_NAME, session.id, {
      ...BASE_COOKIE_OPTIONS,
      maxAge: 7 * 24 * 60 * 60 * 1000,
    });
    res.type('html').send(renderOAuthCallbackHtml(true, 'jira'));
  } catch (err) {
    console.error('Jira OAuth callback error:', err instanceof Error ? err.message : 'unknown');
    res
      .status(500)
      .type('html')
      .send(renderOAuthCallbackHtml(false, 'jira', 'Jira token exchange failed'));
  }
});

// ============================================================================
// 3. Connection Status & Source Configuration Routes
// ============================================================================

app.get('/api/auth/status', (req, res) => {
  const sid = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
  const session = getSession(sid);
  const appUrl = getAppUrl();

  res.json({
    github: {
      configured: Boolean(process.env['GITHUB_CLIENT_ID'] && process.env['GITHUB_CLIENT_SECRET']),
      connected: Boolean(session?.github),
      login: session?.github?.login || null,
      name: session?.github?.name || null,
      avatarUrl: session?.github?.avatarUrl || null,
    },
    jira: {
      configured: Boolean(process.env['JIRA_CLIENT_ID'] && process.env['JIRA_CLIENT_SECRET']),
      connected: Boolean(session?.jira),
      userName: session?.jira?.userName || null,
      siteName: session?.jira?.siteName || null,
      siteUrl: session?.jira?.siteUrl || null,
      cloudId: session?.jira?.cloudId || null,
      sites: session?.jira?.sites || [],
    },
    publicGithubHandle: session?.publicGithubHandle || null,
    syncIntervalSec: session?.syncIntervalSec ?? 60,
    callbackUrls: {
      github: `${appUrl}/auth/callback/github`,
      jira: `${appUrl}/auth/callback/jira`,
    },
    webhookUrls: {
      github: `${appUrl}/api/webhooks/github`,
      jira: `${appUrl}/api/webhooks/jira`,
    },
  });
});

app.post('/api/auth/disconnect', async (req, res) => {
  if (!requireAllowedOrigin(req, res)) return;
  const sid = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
  const session = getSession(sid);
  const provider = String((req.body as Record<string, unknown>)?.['provider'] || 'all');

  if (session) {
    if (provider === 'github') {
      delete session.github;
      delete session.publicGithubHandle;
    } else if (provider === 'jira') {
      delete session.jira;
    } else {
      deleteSession(session.id);
      res.clearCookie(SESSION_COOKIE_NAME, BASE_COOKIE_OPTIONS);
      res.json({ ok: true });
      return;
    }
    await syncSessionAndBroadcast(session, 'config');
  }

  res.json({ ok: true });
});

app.post('/api/sources/public-github', async (req, res) => {
  if (!requireAllowedOrigin(req, res)) return;
  const rawHandle = String((req.body as Record<string, unknown>)?.['handle'] || '').trim().replace(/^@/, '');

  const existingSid = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
  const session = getOrCreateSession(existingSid);

  if (!rawHandle) {
    delete session.publicGithubHandle;
  } else {
    if (!isValidGithubHandle(rawHandle)) {
      res.status(400).json({ error: '올바른 GitHub 사용자명 또는 조직 이름을 입력해 주세요.' });
      return;
    }
    session.publicGithubHandle = rawHandle;
  }

  res.cookie(SESSION_COOKIE_NAME, session.id, {
    ...BASE_COOKIE_OPTIONS,
    maxAge: 7 * 24 * 60 * 60 * 1000,
  });

  const payload = await syncSessionAndBroadcast(session, 'config');
  res.json({ ok: true, payload });
});

app.post('/api/sources/jira-site', async (req, res) => {
  if (!requireAllowedOrigin(req, res)) return;
  const sid = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
  const session = getSession(sid);
  if (!session?.jira) {
    res.status(401).json({ error: 'Jira가 연동되어 있지 않습니다.' });
    return;
  }
  const cloudId = String((req.body as Record<string, unknown>)?.['cloudId'] || '');
  const matched = session.jira.sites.find((s) => s.id === cloudId);
  if (!matched) {
    res.status(400).json({ error: '허용되지 않은 Jira 사이트입니다.' });
    return;
  }
  session.jira.cloudId = matched.id;
  session.jira.siteName = matched.name;
  session.jira.siteUrl = matched.url;

  const payload = await syncSessionAndBroadcast(session, 'config');
  res.json({ ok: true, payload });
});

app.post('/api/sources/sync-interval', (req, res) => {
  if (!requireAllowedOrigin(req, res)) return;
  const allowed = new Set([0, 30, 60, 300]);
  const sec = Number((req.body as Record<string, unknown>)?.['intervalSec']);
  if (!allowed.has(sec)) {
    res.status(400).json({ error: '지원하지 않는 동기화 주기입니다.' });
    return;
  }
  const existingSid = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
  const session = getOrCreateSession(existingSid);
  session.syncIntervalSec = sec;
  res.cookie(SESSION_COOKIE_NAME, session.id, {
    ...BASE_COOKIE_OPTIONS,
    maxAge: 7 * 24 * 60 * 60 * 1000,
  });
  res.json({ ok: true, syncIntervalSec: sec });
});

// ============================================================================
// 4. Dashboard Data, Manual Refresh & Real-Time SSE Stream
// ============================================================================

app.get('/api/dashboard/data', async (req, res) => {
  const sid = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
  const session = getSession(sid);
  const payload = await aggregateDashboardForSession(session);
  res.json(payload);
});

app.post('/api/dashboard/refresh', async (req, res) => {
  if (!requireAllowedOrigin(req, res)) return;
  const sid = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
  const session = getSession(sid);
  const payload = await syncSessionAndBroadcast(session, 'manual');
  res.json({ ok: true, payload });
});

app.get('/api/live/stream', async (req, res) => {
  const sid = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
  const session = getSession(sid);

  res.setHeader('Content-Type', 'text/event-stream; charset=utf-8');
  res.setHeader('Cache-Control', 'no-cache, no-transform');
  res.setHeader('Connection', 'keep-alive');
  res.setHeader('X-Accel-Buffering', 'no');
  res.flushHeaders?.();

  const clientId = registerSseClient(session ? session.id : null, res);

  // Send immediate initial snapshot on connect
  const initialPayload = await aggregateDashboardForSession(session);
  res.write(`event: dashboard\ndata: ${JSON.stringify({ reason: 'initial', payload: initialPayload })}\n\n`);

  req.on('close', () => {
    unregisterSseClient(clientId);
  });
});

// ============================================================================
// 5. Real-Time Webhook Receivers (GitHub & Jira)
// ============================================================================

function verifyGithubWebhookSignature(rawBody: Buffer | undefined, signatureHeader: string | undefined): boolean {
  const secret = process.env['GITHUB_WEBHOOK_SECRET'];
  if (!secret) return true; // Secret optional for initial testing; enforced whenever configured
  if (!rawBody || !signatureHeader || !signatureHeader.startsWith('sha256=')) return false;
  const expected = `sha256=${crypto.createHmac('sha256', secret).update(rawBody).digest('hex')}`;
  const a = Buffer.from(expected, 'utf8');
  const b = Buffer.from(signatureHeader, 'utf8');
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

app.post('/api/webhooks/github', (req, res) => {
  const rawBody = (req as Request & { rawBody?: Buffer }).rawBody;
  const sig = req.headers['x-hub-signature-256'];
  if (!verifyGithubWebhookSignature(rawBody, typeof sig === 'string' ? sig : undefined)) {
    res.status(401).json({ error: 'Invalid webhook signature' });
    return;
  }

  const eventType = String(req.headers['x-github-event'] || 'event');
  const body = (req.body as Record<string, unknown>) || {};
  const repoObj = (body['repository'] as Record<string, unknown> | undefined) || {};
  const repoName = String(repoObj['name'] || 'github');
  const senderObj = (body['sender'] as Record<string, unknown> | undefined) || {};
  const actor = String(senderObj['login'] || 'webhook');
  const prObj = (body['pull_request'] as Record<string, unknown> | undefined) || {};
  const issObj = (body['issue'] as Record<string, unknown> | undefined) || {};
  const headCommit = (body['head_commit'] as Record<string, unknown> | undefined) || {};

  const title =
    String(prObj['title'] || issObj['title'] || headCommit['message'] || `GitHub ${eventType} received`)
      .split('\n')[0]
      .slice(0, 120);
  const url = sanitizeHttpsUrl(
    String(prObj['html_url'] || issObj['html_url'] || headCommit['url'] || repoObj['html_url'] || ''),
  );

  void triggerWebhookRefresh('GitHub', {
    id: `wh-gh-${Date.now()}`,
    source: 'GitHub',
    kind: `Webhook · ${eventType}`,
    title,
    repoOrProject: repoName,
    actor,
    timestamp: new Date().toISOString(),
    url,
  });

  res.status(202).json({ accepted: true });
});

app.post('/api/webhooks/jira', (req, res) => {
  const expectedSecret = process.env['JIRA_WEBHOOK_SECRET'];
  if (expectedSecret) {
    const provided =
      (typeof req.headers['x-jira-webhook-secret'] === 'string' && req.headers['x-jira-webhook-secret']) ||
      (typeof req.query['secret'] === 'string' && req.query['secret']) ||
      '';
    const a = Buffer.from(expectedSecret, 'utf8');
    const b = Buffer.from(provided, 'utf8');
    if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) {
      res.status(401).json({ error: 'Invalid Jira webhook secret' });
      return;
    }
  }

  const body = (req.body as Record<string, unknown>) || {};
  const webhookEvent = String(body['webhookEvent'] || 'jira:issue_updated');
  const issue = (body['issue'] as Record<string, unknown> | undefined) || {};
  const fields = (issue['fields'] as Record<string, unknown> | undefined) || {};
  const key = String(issue['key'] || 'JIRA');
  const summary = String(fields['summary'] || webhookEvent).slice(0, 120);
  const userObj = (body['user'] as Record<string, unknown> | undefined) || {};
  const actor = String(userObj['displayName'] || 'jira-webhook');

  void triggerWebhookRefresh('Jira', {
    id: `wh-jira-${Date.now()}`,
    source: 'Jira',
    kind: `Webhook · ${webhookEvent.replace('jira:', '')}`,
    title: `${key}: ${summary}`,
    repoOrProject: key.split('-')[0] || 'JIRA',
    actor,
    timestamp: new Date().toISOString(),
    url: null,
  });

  res.status(202).json({ accepted: true });
});

// ============================================================================
// 6. Vite Dev Middleware / Production Static Serving
// ============================================================================

async function startServer(): Promise<void> {
  const port = Number(process.env['PORT'] || 3000);
  if (process.env['NODE_ENV'] !== 'production') {
    const vite = await createViteServer({
      server: { middlewareMode: true },
      appType: 'mpa',
    });
    app.use(vite.middlewares);
  } else {
    const distPath = path.resolve('dist');
    app.use(express.static(distPath));
    app.get(/.*/, (_req, res) => {
      res.sendFile(path.join(distPath, 'index.html'));
    });
  }

  app.listen(port, '0.0.0.0', () => {
    console.log(`Folio Engineering Pulse listening on http://0.0.0.0:${port}`);
  });
}

void startServer();

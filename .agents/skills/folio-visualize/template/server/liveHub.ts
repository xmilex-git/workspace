import crypto from 'node:crypto';
import type { Response } from 'express';
import { getSession, listActiveSessions, type UserSession } from './oauthHelpers.ts';
import { aggregateDashboardForSession, type DashboardPayload, type ActivityEventItem } from './dataAggregator.ts';

interface SseClient {
  id: string;
  sessionId: string | null;
  res: Response;
  connectedAt: number;
}

const globalHub = globalThis as typeof globalThis & {
  __folioLiveClients?: Map<string, SseClient>;
  __folioSyncTicker?: ReturnType<typeof setInterval>;
  __folioHeartbeatTicker?: ReturnType<typeof setInterval>;
  __folioInFlightSync?: Set<string>;
};

const clients = (globalHub.__folioLiveClients ??= new Map());
const inFlightSync = (globalHub.__folioInFlightSync ??= new Set());

function writeSseEvent(res: Response, eventName: string, data: unknown): void {
  try {
    const serialized = JSON.stringify(data);
    res.write(`event: ${eventName}\ndata: ${serialized}\n\n`);
  } catch {
    // Ignore closed socket writes
  }
}

function hashPayload(payload: DashboardPayload): string {
  const stable = {
    total: payload.kpis.totalWorkItems,
    output: payload.kpis.outputVolume,
    rate: payload.kpis.completionRate,
    topFeed: payload.liveFeed.slice(0, 5).map((e) => e.id),
    mode: payload.meta.mode,
    gh: payload.meta.githubHandle,
    jr: payload.meta.jiraSiteName,
  };
  return crypto.createHash('sha256').update(JSON.stringify(stable)).digest('hex');
}

export function registerSseClient(sessionId: string | null, res: Response): string {
  const clientId = crypto.randomBytes(12).toString('hex');
  clients.set(clientId, {
    id: clientId,
    sessionId,
    res,
    connectedAt: Date.now(),
  });
  ensureTickersStarted();
  return clientId;
}

export function unregisterSseClient(clientId: string): void {
  clients.delete(clientId);
}

export function broadcastDashboardToSession(
  sessionId: string | null,
  payload: DashboardPayload,
  reason: 'initial' | 'poll' | 'manual' | 'webhook' | 'config',
): void {
  for (const client of clients.values()) {
    if (client.sessionId === sessionId) {
      writeSseEvent(client.res, 'dashboard', { reason, payload });
    }
  }
}

export function broadcastActivityToast(
  sessionId: string | null,
  event: ActivityEventItem,
): void {
  for (const client of clients.values()) {
    if (sessionId === null || client.sessionId === sessionId) {
      writeSseEvent(client.res, 'activity', event);
    }
  }
}

export async function syncSessionAndBroadcast(
  session: UserSession | null,
  reason: 'poll' | 'manual' | 'webhook' | 'config',
): Promise<DashboardPayload> {
  const key = session ? session.id : '__anon__';
  if (inFlightSync.has(key) && reason === 'poll') {
    return aggregateDashboardForSession(session);
  }
  inFlightSync.add(key);
  try {
    const payload = await aggregateDashboardForSession(session);
    const nextHash = hashPayload(payload);
    const changed = !session || session.lastPayloadHash !== nextHash || reason !== 'poll';
    if (session) {
      session.lastPayloadHash = nextHash;
      session.lastSyncAt = Date.now();
    }
    if (changed) {
      broadcastDashboardToSession(session ? session.id : null, payload, reason);
    } else if (session) {
      // Send lightweight heartbeat sync timestamp even if metrics didn't change
      for (const client of clients.values()) {
        if (client.sessionId === session.id) {
          writeSseEvent(client.res, 'sync_tick', {
            syncedAt: payload.meta.syncedAt,
            changed: false,
          });
        }
      }
    }
    return payload;
  } finally {
    inFlightSync.delete(key);
  }
}

export async function triggerWebhookRefresh(
  source: 'GitHub' | 'Jira',
  summaryEvent: ActivityEventItem,
): Promise<void> {
  // Broadcast live activity toast to all connected viewers immediately
  broadcastActivityToast(null, summaryEvent);

  // Refresh every active session that has at least one connected SSE client
  const activeClientSessions = new Set<string>();
  for (const c of clients.values()) {
    if (c.sessionId) activeClientSessions.add(c.sessionId);
  }

  const sessionsToSync = listActiveSessions().filter((s) => activeClientSessions.has(s.id));
  await Promise.all(
    sessionsToSync.map((sess) => {
      if (source === 'GitHub' && !sess.github && !sess.publicGithubHandle) return Promise.resolve();
      if (source === 'Jira' && !sess.jira) return Promise.resolve();
      return syncSessionAndBroadcast(sess, 'webhook');
    }),
  );
}

function ensureTickersStarted(): void {
  if (!globalHub.__folioHeartbeatTicker) {
    globalHub.__folioHeartbeatTicker = setInterval(() => {
      for (const client of clients.values()) {
        try {
          client.res.write(': heartbeat\n\n');
        } catch {
          clients.delete(client.id);
        }
      }
    }, 20_000);
  }

  if (!globalHub.__folioSyncTicker) {
    globalHub.__folioSyncTicker = setInterval(() => {
      const now = Date.now();
      const connectedSessionIds = new Set<string>();
      for (const c of clients.values()) {
        if (c.sessionId) connectedSessionIds.add(c.sessionId);
      }

      for (const sid of connectedSessionIds) {
        const sess = getSession(sid);
        if (!sess) continue;
        if (!sess.github && !sess.jira && !sess.publicGithubHandle) continue;
        if (sess.syncIntervalSec <= 0) continue; // Manual mode
        const elapsedMs = now - (sess.lastSyncAt || 0);
        if (elapsedMs >= sess.syncIntervalSec * 1000) {
          void syncSessionAndBroadcast(sess, 'poll');
        }
      }
    }, 10_000);
  }
}

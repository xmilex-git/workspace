export {};

interface AuthStatusResponse {
  github: {
    configured: boolean;
    connected: boolean;
    login: string | null;
    name: string | null;
    avatarUrl: string | null;
  };
  jira: {
    configured: boolean;
    connected: boolean;
    userName: string | null;
    siteName: string | null;
    siteUrl: string | null;
    cloudId: string | null;
    sites: Array<{ id: string; name: string; url: string }>;
  };
  publicGithubHandle: string | null;
  syncIntervalSec: number;
  callbackUrls: {
    github: string;
    jira: string;
  };
  webhookUrls: {
    github: string;
    jira: string;
  };
}

interface ActivityEventItem {
  id: string;
  source: 'GitHub' | 'Jira';
  kind: string;
  title: string;
  repoOrProject: string;
  actor: string;
  timestamp: string;
  url: string | null;
}

interface DashboardEnvelope {
  reason: string;
  payload: Record<string, unknown>;
}

declare global {
  interface Window {
    __folioApplyDashboard?: (payload: Record<string, unknown>, reason?: string) => void;
    __folioPrependActivity?: (event: ActivityEventItem) => void;
    __folioOpenControlPanel?: (focusIntegrations?: boolean) => void;
  }
}

function isTrustedOAuthOrigin(origin: string): boolean {
  return origin === window.location.origin;
}

function formatTimeShort(iso: string): string {
  try {
    const d = new Date(iso);
    return d.toLocaleTimeString('ko-KR', { hour: '2-digit', minute: '2-digit', second: '2-digit' });
  } catch {
    return '--:--:--';
  }
}

function initLiveSync(): void {
  const ghConnectBtn = document.getElementById('ghConnectBtn') as HTMLButtonElement | null;
  const ghDisconnectBtn = document.getElementById('ghDisconnectBtn') as HTMLButtonElement | null;
  const ghStatusBadge = document.getElementById('ghStatusBadge');
  const ghStatusDetail = document.getElementById('ghStatusDetail');

  const jiraConnectBtn = document.getElementById('jiraConnectBtn') as HTMLButtonElement | null;
  const jiraDisconnectBtn = document.getElementById('jiraDisconnectBtn') as HTMLButtonElement | null;
  const jiraStatusBadge = document.getElementById('jiraStatusBadge');
  const jiraStatusDetail = document.getElementById('jiraStatusDetail');
  const jiraSiteWrap = document.getElementById('jiraSiteWrap');
  const jiraSiteSelect = document.getElementById('jiraSiteSelect') as HTMLSelectElement | null;

  const publicGhForm = document.getElementById('publicGhForm') as HTMLFormElement | null;
  const publicGhInput = document.getElementById('publicGhInput') as HTMLInputElement | null;
  const publicGhSubmit = document.getElementById('publicGhSubmit') as HTMLButtonElement | null;
  const publicGhClear = document.getElementById('publicGhClear') as HTMLButtonElement | null;

  const syncNowBtn = document.getElementById('syncNowBtn') as HTMLButtonElement | null;
  const syncStatusMsg = document.getElementById('syncStatusMsg');
  const syncLastTime = document.getElementById('syncLastTime');
  const sseStateBadge = document.getElementById('sseStateBadge');

  const bandLiveBtn = document.getElementById('bandLiveBtn') as HTMLButtonElement | null;
  const bandLiveLabel = document.getElementById('bandLiveLabel');
  const bandLiveDot = document.getElementById('bandLiveDot');

  const toastEl = document.getElementById('liveToast');
  const toastTitle = document.getElementById('liveToastTitle');
  const toastSub = document.getElementById('liveToastSub');

  const cbGhEl = document.getElementById('cbUrlGithub');
  const cbJiraEl = document.getElementById('cbUrlJira');
  const whGhEl = document.getElementById('whUrlGithub');
  const whJiraEl = document.getElementById('whUrlJira');

  let activePopup: Window | null = null;
  let popupPollTimer: number | null = null;
  let eventSource: EventSource | null = null;
  let reconnectTimer: number | null = null;
  let toastTimer: number | null = null;

  function showToast(title: string, sub: string): void {
    if (!toastEl || !toastTitle || !toastSub) return;
    toastTitle.textContent = title;
    toastSub.textContent = sub;
    toastEl.hidden = false;
    requestAnimationFrame(() => toastEl.classList.add('is-visible'));
    if (toastTimer !== null) window.clearTimeout(toastTimer);
    toastTimer = window.setTimeout(() => {
      toastEl.classList.remove('is-visible');
      window.setTimeout(() => {
        if (!toastEl.classList.contains('is-visible')) toastEl.hidden = true;
      }, 220);
    }, 4500);
  }

  function setStatusMessage(msg: string, isError = false): void {
    if (!syncStatusMsg) return;
    syncStatusMsg.textContent = msg;
    syncStatusMsg.style.color = isError ? 'var(--vermilion-ink)' : 'var(--ink-2)';
  }

  function setSseState(state: 'connected' | 'reconnecting' | 'offline'): void {
    if (sseStateBadge) {
      sseStateBadge.textContent =
        state === 'connected' ? 'SSE 실시간 연결됨' : state === 'reconnecting' ? '재연결 중…' : '오프라인';
    }
    if (bandLiveDot) {
      bandLiveDot.classList.toggle('is-live', state === 'connected');
    }
  }

  function stopPopupPolling(): void {
    if (popupPollTimer !== null) {
      window.clearInterval(popupPollTimer);
      popupPollTimer = null;
    }
  }

  async function refreshStatus(): Promise<AuthStatusResponse | null> {
    try {
      const resp = await fetch('/api/auth/status', { credentials: 'include' });
      if (!resp.ok) return null;
      const status = (await resp.json()) as AuthStatusResponse;

      // Update callback & webhook URLs using exact runtime origin
      const origin = window.location.origin;
      if (cbGhEl) cbGhEl.textContent = `${origin}/auth/callback/github`;
      if (cbJiraEl) cbJiraEl.textContent = `${origin}/auth/callback/jira`;
      if (whGhEl) whGhEl.textContent = `${origin}/api/webhooks/github`;
      if (whJiraEl) whJiraEl.textContent = `${origin}/api/webhooks/jira`;

      // GitHub UI
      if (ghStatusBadge && ghStatusDetail && ghConnectBtn && ghDisconnectBtn) {
        if (status.github.connected) {
          ghStatusBadge.textContent = 'OAuth 연동됨';
          ghStatusBadge.classList.add('is-active');
          ghStatusDetail.textContent = `@${status.github.login || ''} (${status.github.name || 'GitHub'})`;
          ghConnectBtn.hidden = true;
          ghDisconnectBtn.hidden = false;
        } else if (status.publicGithubHandle) {
          ghStatusBadge.textContent = '공개 핸들 연동';
          ghStatusBadge.classList.add('is-active');
          ghStatusDetail.textContent = `@${status.publicGithubHandle} (공개 저장소 실시간 조회)`;
          ghConnectBtn.hidden = false;
          ghConnectBtn.textContent = status.github.configured ? 'GitHub OAuth로 업그레이드' : 'GitHub OAuth 연동';
          ghDisconnectBtn.hidden = false;
        } else {
          ghStatusBadge.textContent = status.github.configured ? '연동 가능' : 'Secrets 설정 필요';
          ghStatusBadge.classList.remove('is-active');
          ghStatusDetail.textContent = status.github.configured
            ? 'Private/Public 저장소, PR, 이슈 및 커밋을 실시간 동기화합니다.'
            : 'Settings > Secrets에 GITHUB_CLIENT_ID / SECRET 설정 후 연동하거나 아래 공개 핸들을 입력하세요.';
          ghConnectBtn.hidden = false;
          ghConnectBtn.textContent = 'GitHub OAuth 연동';
          ghDisconnectBtn.hidden = true;
        }
      }

      if (publicGhInput && status.publicGithubHandle && !publicGhInput.matches(':focus')) {
        publicGhInput.value = status.publicGithubHandle;
      }
      if (publicGhClear) {
        publicGhClear.hidden = !status.publicGithubHandle;
      }

      // Jira UI
      if (jiraStatusBadge && jiraStatusDetail && jiraConnectBtn && jiraDisconnectBtn) {
        if (status.jira.connected) {
          jiraStatusBadge.textContent = 'OAuth 연동됨';
          jiraStatusBadge.classList.add('is-active');
          jiraStatusDetail.textContent = `${status.jira.siteName || 'Jira Cloud'} (${status.jira.userName || ''})`;
          jiraConnectBtn.hidden = true;
          jiraDisconnectBtn.hidden = false;

          if (jiraSiteWrap && jiraSiteSelect) {
            if (status.jira.sites.length > 1) {
              jiraSiteWrap.hidden = false;
              jiraSiteSelect.innerHTML = '';
              status.jira.sites.forEach((site) => {
                const opt = document.createElement('option');
                opt.value = site.id;
                opt.textContent = site.name;
                opt.selected = site.id === status.jira.cloudId;
                jiraSiteSelect.appendChild(opt);
              });
            } else {
              jiraSiteWrap.hidden = true;
            }
          }
        } else {
          jiraStatusBadge.textContent = status.jira.configured ? '연동 가능' : 'Secrets 설정 필요';
          jiraStatusBadge.classList.remove('is-active');
          jiraStatusDetail.textContent = status.jira.configured
            ? 'Jira Cloud 프로젝트, 스프린트 티켓 및 상태 전환을 실시간 동기화합니다.'
            : 'Settings > Secrets에 JIRA_CLIENT_ID / SECRET 설정 후 원클릭 연동할 수 있습니다.';
          jiraConnectBtn.hidden = false;
          jiraDisconnectBtn.hidden = true;
          if (jiraSiteWrap) jiraSiteWrap.hidden = true;
        }
      }

      // Sync interval chips
      document.querySelectorAll<HTMLButtonElement>('[data-sync-interval]').forEach((btn) => {
        const val = Number(btn.getAttribute('data-sync-interval'));
        btn.setAttribute('aria-pressed', String(val === status.syncIntervalSec));
      });

      // Top header band label
      if (bandLiveLabel) {
        const activeParts: string[] = [];
        if (status.github.connected || status.publicGithubHandle) activeParts.push('GH');
        if (status.jira.connected) activeParts.push('JIRA');
        bandLiveLabel.textContent = activeParts.length > 0 ? `LIVE · ${activeParts.join('+')}` : '연동 · LIVE';
      }

      return status;
    } catch {
      return null;
    }
  }

  function connectSse(): void {
    if (eventSource) {
      eventSource.close();
      eventSource = null;
    }
    if (reconnectTimer !== null) {
      window.clearTimeout(reconnectTimer);
      reconnectTimer = null;
    }

    const es = new EventSource('/api/live/stream', { withCredentials: true });
    eventSource = es;

    es.onopen = () => {
      setSseState('connected');
    };

    es.addEventListener('dashboard', (ev) => {
      try {
        const msg = JSON.parse((ev as MessageEvent).data) as DashboardEnvelope;
        if (msg.payload && typeof window.__folioApplyDashboard === 'function') {
          window.__folioApplyDashboard(msg.payload, msg.reason);
        }
        const meta = (msg.payload?.['meta'] as Record<string, unknown> | undefined) || {};
        const syncedAt = typeof meta['syncedAt'] === 'string' ? meta['syncedAt'] : new Date().toISOString();
        if (syncLastTime) syncLastTime.textContent = `최근 동기화 ${formatTimeShort(syncedAt)}`;

        if (msg.reason === 'poll') {
          showToast('실시간 데이터 업데이트 완료', `GitHub / Jira 변경 사항이 반영되었습니다 (${formatTimeShort(syncedAt)})`);
        } else if (msg.reason === 'webhook') {
          showToast('웹훅 실시간 반영', '외부 이벤트가 감지되어 모든 차트를 갱신했습니다.');
        } else if (msg.reason === 'manual') {
          setStatusMessage(`동기화 완료 (${formatTimeShort(syncedAt)})`);
        }
      } catch {
        // Ignore malformed SSE payload
      }
    });

    es.addEventListener('sync_tick', (ev) => {
      try {
        const data = JSON.parse((ev as MessageEvent).data) as { syncedAt?: string };
        if (data.syncedAt && syncLastTime) {
          syncLastTime.textContent = `최근 확인 ${formatTimeShort(data.syncedAt)}`;
        }
      } catch {
        // Ignore
      }
    });

    es.addEventListener('activity', (ev) => {
      try {
        const item = JSON.parse((ev as MessageEvent).data) as ActivityEventItem;
        if (typeof window.__folioPrependActivity === 'function') {
          window.__folioPrependActivity(item);
        }
        showToast(`${item.source} · ${item.kind}`, item.title);
      } catch {
        // Ignore
      }
    });

    es.onerror = () => {
      setSseState('reconnecting');
      es.close();
      eventSource = null;
      reconnectTimer = window.setTimeout(connectSse, 4000);
    };
  }

  async function startOAuthPopup(provider: 'github' | 'jira', triggerBtn: HTMLButtonElement): Promise<void> {
    const originalText = triggerBtn.textContent || '';
    triggerBtn.disabled = true;
    triggerBtn.textContent = '인증 창 여는 중…';
    setStatusMessage('');

    try {
      const resp = await fetch(`/api/auth/${provider}/url`, { credentials: 'include' });
      const data = (await resp.json()) as { url?: string; error?: string };
      if (!resp.ok || !data.url) {
        setStatusMessage(data.error || `${provider.toUpperCase()} 인증 URL을 가져오지 못했습니다.`, true);
        triggerBtn.disabled = false;
        triggerBtn.textContent = originalText;
        return;
      }

      const popup = window.open(data.url, `folio_oauth_${provider}`, 'width=600,height=720');
      if (!popup) {
        setStatusMessage('브라우저 팝업이 차단되었습니다. 팝업을 허용한 뒤 다시 시도해 주세요.', true);
        triggerBtn.disabled = false;
        triggerBtn.textContent = originalText;
        return;
      }

      activePopup = popup;
      stopPopupPolling();
      popupPollTimer = window.setInterval(async () => {
        if (!popup.closed) return;
        stopPopupPolling();
        activePopup = null;
        triggerBtn.disabled = false;
        triggerBtn.textContent = originalText;
        const st = await refreshStatus();
        if (st && ((provider === 'github' && st.github.connected) || (provider === 'jira' && st.jira.connected))) {
          connectSse();
          showToast(`${provider === 'github' ? 'GitHub' : 'Jira Cloud'} 연동 완료`, '실시간 데이터를 불러오고 있습니다.');
        }
      }, 500);
    } catch {
      setStatusMessage('네트워크 오류가 발생했습니다. 잠시 후 다시 시도해 주세요.', true);
      triggerBtn.disabled = false;
      triggerBtn.textContent = originalText;
    }
  }

  window.addEventListener('message', async (event: MessageEvent) => {
    if (!isTrustedOAuthOrigin(event.origin)) return;
    if (!activePopup || event.source !== activePopup) return;
    const msg = event.data as { type?: string; provider?: string; error?: string } | null;
    if (!msg) return;

    if (msg.type === 'OAUTH_AUTH_SUCCESS') {
      stopPopupPolling();
      activePopup = null;
      if (ghConnectBtn) ghConnectBtn.disabled = false;
      if (jiraConnectBtn) jiraConnectBtn.disabled = false;
      await refreshStatus();
      connectSse();
      setStatusMessage(`${msg.provider === 'jira' ? 'Jira Cloud' : 'GitHub'} 계정이 성공적으로 연동되었습니다.`);
      showToast(`${msg.provider === 'jira' ? 'Jira Cloud' : 'GitHub'} 연동 완료`, '실시간 대시보드 스트림이 시작되었습니다.');
    } else if (msg.type === 'OAUTH_AUTH_ERROR') {
      stopPopupPolling();
      activePopup = null;
      if (ghConnectBtn) ghConnectBtn.disabled = false;
      if (jiraConnectBtn) jiraConnectBtn.disabled = false;
      setStatusMessage(msg.error || 'OAuth 인증에 실패했습니다.', true);
    }
  });

  ghConnectBtn?.addEventListener('click', () => {
    void startOAuthPopup('github', ghConnectBtn);
  });

  jiraConnectBtn?.addEventListener('click', () => {
    void startOAuthPopup('jira', jiraConnectBtn);
  });

  ghDisconnectBtn?.addEventListener('click', async () => {
    await fetch('/api/auth/disconnect', {
      method: 'POST',
      credentials: 'include',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ provider: 'github' }),
    });
    if (publicGhInput) publicGhInput.value = '';
    await refreshStatus();
    connectSse();
    setStatusMessage('GitHub 연동이 해제되었습니다.');
  });

  jiraDisconnectBtn?.addEventListener('click', async () => {
    await fetch('/api/auth/disconnect', {
      method: 'POST',
      credentials: 'include',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ provider: 'jira' }),
    });
    await refreshStatus();
    connectSse();
    setStatusMessage('Jira Cloud 연동이 해제되었습니다.');
  });

  jiraSiteSelect?.addEventListener('change', async () => {
    setStatusMessage('Jira 사이트 전환 중…');
    const resp = await fetch('/api/sources/jira-site', {
      method: 'POST',
      credentials: 'include',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cloudId: jiraSiteSelect.value }),
    });
    if (resp.ok) {
      const data = (await resp.json()) as { payload?: Record<string, unknown> };
      if (data.payload && typeof window.__folioApplyDashboard === 'function') {
        window.__folioApplyDashboard(data.payload, 'config');
      }
      await refreshStatus();
      setStatusMessage('선택한 Jira 사이트 데이터를 불러왔습니다.');
    }
  });

  publicGhForm?.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (!publicGhInput || !publicGhSubmit) return;
    const handle = publicGhInput.value.trim().replace(/^@/, '');
    if (!handle) return;

    publicGhSubmit.disabled = true;
    publicGhSubmit.textContent = '불러오는 중…';
    setStatusMessage(`@${handle} 공개 GitHub 데이터를 조회하고 있습니다…`);

    try {
      const resp = await fetch('/api/sources/public-github', {
        method: 'POST',
        credentials: 'include',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ handle }),
      });
      const data = (await resp.json()) as { ok?: boolean; error?: string; payload?: Record<string, unknown> };
      if (!resp.ok) {
        setStatusMessage(data.error || 'GitHub 핸들 조회에 실패했습니다.', true);
      } else {
        if (data.payload && typeof window.__folioApplyDashboard === 'function') {
          window.__folioApplyDashboard(data.payload, 'config');
        }
        await refreshStatus();
        connectSse();
        setStatusMessage(`@${handle} GitHub 실시간 동기화가 활성화되었습니다.`);
        showToast(`GitHub @${handle} 연동됨`, '저장소·PR·이슈 데이터를 실시간 반영했습니다.');
      }
    } catch {
      setStatusMessage('GitHub 조회 중 네트워크 오류가 발생했습니다.', true);
    } finally {
      publicGhSubmit.disabled = false;
      publicGhSubmit.textContent = '적용';
    }
  });

  publicGhClear?.addEventListener('click', async () => {
    await fetch('/api/sources/public-github', {
      method: 'POST',
      credentials: 'include',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ handle: '' }),
    });
    if (publicGhInput) publicGhInput.value = '';
    await refreshStatus();
    connectSse();
    setStatusMessage('공개 GitHub 핸들 연동을 해제했습니다.');
  });

  document.querySelectorAll<HTMLButtonElement>('[data-sync-interval]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const intervalSec = Number(btn.getAttribute('data-sync-interval'));
      const resp = await fetch('/api/sources/sync-interval', {
        method: 'POST',
        credentials: 'include',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ intervalSec }),
      });
      if (resp.ok) {
        document.querySelectorAll<HTMLButtonElement>('[data-sync-interval]').forEach((b) => {
          b.setAttribute('aria-pressed', String(b === btn));
        });
        setStatusMessage(intervalSec === 0 ? '수동 동기화 모드로 전환했습니다.' : `${intervalSec}초 주기로 자동 라이브 업데이트합니다.`);
      }
    });
  });

  syncNowBtn?.addEventListener('click', async () => {
    syncNowBtn.disabled = true;
    const orig = syncNowBtn.textContent || '지금 동기화';
    syncNowBtn.textContent = '동기화 중…';
    try {
      const resp = await fetch('/api/dashboard/refresh', {
        method: 'POST',
        credentials: 'include',
      });
      if (resp.ok) {
        const data = (await resp.json()) as { payload?: Record<string, unknown> };
        if (data.payload && typeof window.__folioApplyDashboard === 'function') {
          window.__folioApplyDashboard(data.payload, 'manual');
        }
        setStatusMessage(`수동 동기화 완료 (${formatTimeShort(new Date().toISOString())})`);
      }
    } catch {
      setStatusMessage('동기화 요청 중 오류가 발생했습니다.', true);
    } finally {
      syncNowBtn.disabled = false;
      syncNowBtn.textContent = orig;
    }
  });

  bandLiveBtn?.addEventListener('click', () => {
    if (typeof window.__folioOpenControlPanel === 'function') {
      window.__folioOpenControlPanel(true);
    }
  });

  // Copy buttons for callback / webhook URLs
  document.querySelectorAll<HTMLButtonElement>('[data-copy-target]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const targetId = btn.getAttribute('data-copy-target');
      const targetEl = targetId ? document.getElementById(targetId) : null;
      if (!targetEl?.textContent) return;
      try {
        await navigator.clipboard.writeText(targetEl.textContent);
        const old = btn.textContent;
        btn.textContent = '복사됨';
        window.setTimeout(() => {
          btn.textContent = old;
        }, 1400);
      } catch {
        // Ignore clipboard errors in restricted frames
      }
    });
  });

  void refreshStatus();
  connectSse();
}

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', initLiveSync);
} else {
  initLiveSync();
}

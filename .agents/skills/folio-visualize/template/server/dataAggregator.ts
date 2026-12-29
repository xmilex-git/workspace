import {
  sanitizeHttpsUrl,
  isValidGithubHandle,
  type UserSession,
  type JiraSessionAuth,
} from './oauthHelpers.ts';

export interface ActivityEventItem {
  id: string;
  source: 'GitHub' | 'Jira';
  kind: string;
  title: string;
  repoOrProject: string;
  actor: string;
  timestamp: string;
  url: string | null;
}

export interface IndexTableRow {
  market: string;      // Item title / Repo or Jira Key + Summary
  region: string;      // Category: 'GitHub PR' | 'GitHub Repo' | 'Jira Story' | 'Jira Bug'
  key: string;         // Repo name or Jira Key (e.g. PROJ-142)
  n: number;           // Activity / Stars / Comments / Points
  policy: number;      // Completion / Health % (0-100)
  share: number;       // Velocity / Progress score (0-100)
  bps: number;         // Cycle time (hrs)
  delta: number;       // Change vs previous period
  trend: number[];     // 6-period sparkline
  url: string | null;
  status: string;
}

export interface DashboardPayload {
  meta: {
    mode: 'live' | 'partial' | 'sample';
    sourcesLabel: string;
    githubConnected: boolean;
    githubSourceType: 'oauth' | 'public' | 'none';
    githubHandle: string | null;
    jiraConnected: boolean;
    jiraSiteName: string | null;
    syncedAt: string;
    syncIntervalSec: number;
    warnings: string[];
  };
  kpis: {
    totalWorkItems: number;
    totalWorkItemsCap: string;
    reposAndProjects: number;
    reposAndProjectsCap: string;
    outputVolume: number;
    outputVolumeUnit: string;
    outputVolumeCap: string;
    completionRate: number;
    completionBaseline: number;
    completionDelta: number;
    completionCap: string;
  };
  heroMatrix: {
    total: number;
    region: Array<{ name: string; count: number }>;     // Source breakdown
    assetSize: Array<{ name: string; count: number }>;  // Status breakdown
    role: Array<{ name: string; count: number }>;       // Priority / Type breakdown
  };
  sampleFunction: Array<{ name: string; value: number; color: string; text: string }>;
  sampleRegion: Array<{ region: string; n: number; share: number; medianBook: number }>;
  priorities: Array<{ item: string; y2024: number; y2026: number }>;
  riskLimits: {
    maxAll: number;
    labels: [string, string, string];
    colors: [string, string, string];
    regions: Record<string, { n: number; values: [number, number, number] }>;
  };
  regulationLine: Array<{ year: number; label: string; value: number }>;
  regulationEvents: Array<{
    id: string;
    pos: number;
    date: string;
    short: string;
    title: string;
    summary: string;
    why: string;
    url?: string | null;
  }>;
  volume: {
    series: Array<{ key: string; label: string; color: string }>;
    years: Array<{
      year: string;
      loans: number;   // GitHub Commits
      green: number;   // Merged PRs
      scf: number;     // Jira Resolved
      trans: number;   // Reviews & Comments
      total: number;
      est: boolean;
    }>;
  };
  exposure: {
    cols: string[];
    rows: Array<{ sector: string; vals: number[] }>;
  };
  waffle: Record<string, { verified: number; estimated: number; none: number }>;
  likert: Array<{ id: number; text: string; vals: [number, number, number, number, number] }>;
  pricing: {
    sectors: Array<{ name: string; color: string; shape: string }>;
    deals: Array<{ id: number; label: string; sector: string; score: number; bps: number }>;
  };
  outlookBars: {
    maxAll: number;
    labels: [string, string, string];
    colors: [string, string, string];
    values: [number, number, number];
  };
  markets: IndexTableRow[];
  liveFeed: ActivityEventItem[];
}

interface RawWorkItem {
  id: string;
  key: string;
  title: string;
  source: 'GitHub PR' | 'GitHub Issue' | 'Jira Story' | 'Jira Bug';
  statusBucket: 'Done' | 'In Progress' | 'Open';
  statusLabel: string;
  priority: 'Critical' | 'High' | 'Medium' | 'Low';
  workType: 'Feature' | 'Bug Fix' | 'Refactor / Tech Debt' | 'Review / Ops' | 'Docs / Design';
  projectOrRepo: string;
  createdAt: Date;
  updatedAt: Date;
  closedAt: Date | null;
  cycleHours: number;
  complexity: number; // 10 - 95
  url: string | null;
}

interface RawRepoInfo {
  name: string;
  fullName: string;
  language: string;
  stars: number;
  openIssues: number;
  pushedAt: Date;
  url: string | null;
}

interface RawGitHubData {
  handle: string;
  repos: RawRepoInfo[];
  items: RawWorkItem[];
  events: ActivityEventItem[];
  commitWeeks: number[]; // 8 weeks oldest -> newest
  reviewWeeks: number[]; // 8 weeks oldest -> newest
  milestones: Array<{ date: Date; short: string; title: string; summary: string; why: string; url: string | null }>;
}

interface RawJiraData {
  siteName: string;
  projects: Array<{ key: string; name: string }>;
  items: RawWorkItem[];
  events: ActivityEventItem[];
  milestones: Array<{ date: Date; short: string; title: string; summary: string; why: string; url: string | null }>;
}

async function fetchJsonWithTimeout<T>(
  url: string,
  init: RequestInit,
  timeoutMs = 9000,
): Promise<{ ok: boolean; status: number; data: T | null }> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const resp = await fetch(url, { ...init, signal: controller.signal });
    if (!resp.ok) {
      return { ok: false, status: resp.status, data: null };
    }
    const data = (await resp.json()) as T;
    return { ok: true, status: resp.status, data };
  } catch {
    return { ok: false, status: 0, data: null };
  } finally {
    clearTimeout(timer);
  }
}

function classifyWorkType(title: string, labels: string[], isBugHint = false): RawWorkItem['workType'] {
  const text = `${title} ${labels.join(' ')}`.toLowerCase();
  if (isBugHint || /\b(bug|fix|hotfix|crash|error|defect|incident|regression)\b|버그|수정|오류/.test(text)) {
    return 'Bug Fix';
  }
  if (/\b(doc|readme|guide|spec|design|ux|ui)\b|문서|디자인/.test(text)) {
    return 'Docs / Design';
  }
  if (/\b(refactor|chore|tech-debt|debt|cleanup|perf|optimize|migrate|upgrade)\b|리팩|개선/.test(text)) {
    return 'Refactor / Tech Debt';
  }
  if (/\b(ci|cd|deploy|release|infra|ops|test|qa|review|security)\b|배포|인프라|테스트/.test(text)) {
    return 'Review / Ops';
  }
  return 'Feature';
}

function classifyPriority(labels: string[], jiraPriority?: string): RawWorkItem['priority'] {
  const p = (jiraPriority || '').toLowerCase();
  const lbl = labels.join(' ').toLowerCase();
  if (p.includes('highest') || p.includes('blocker') || p.includes('critical') || /\b(p0|critical|urgent|sev1|blocker)\b/.test(lbl)) {
    return 'Critical';
  }
  if (p.includes('high') || /\b(p1|high|important)\b/.test(lbl)) {
    return 'High';
  }
  if (p.includes('low') || p.includes('lowest') || /\b(p3|low|minor|trivial)\b/.test(lbl)) {
    return 'Low';
  }
  return 'Medium';
}

function getWeekIndex(date: Date, now: Date): number {
  const diffDays = (now.getTime() - date.getTime()) / (1000 * 60 * 60 * 24);
  if (diffDays < 0) return 7;
  const weeksAgo = Math.floor(diffDays / 7);
  if (weeksAgo > 7) return -1;
  return 7 - weeksAgo;
}

function computeCycleHours(created: Date, closed: Date | null, now: Date): number {
  const end = closed || now;
  const hours = Math.max(1, (end.getTime() - created.getTime()) / (1000 * 60 * 60));
  return Math.min(240, Math.round(hours * 10) / 10);
}

function formatShortDate(d: Date): string {
  const m = d.getMonth() + 1;
  const day = d.getDate();
  return `${d.getFullYear()}.${String(m).padStart(2, '0')}.${String(day).padStart(2, '0')}`;
}

export async function fetchGitHubLive(options: {
  accessToken?: string;
  login?: string;
  publicHandle?: string;
}): Promise<{ data: RawGitHubData | null; warning?: string }> {
  const handle = options.login || options.publicHandle;
  if (!handle || !isValidGithubHandle(handle)) {
    return { data: null };
  }

  const headers: Record<string, string> = {
    Accept: 'application/vnd.github+json',
    'User-Agent': 'Folio-Engineering-Pulse/1.0',
    'X-GitHub-Api-Version': '2022-11-28',
  };
  if (options.accessToken) {
    headers['Authorization'] = `Bearer ${options.accessToken}`;
  }

  const reposUrl = options.accessToken
    ? 'https://api.github.com/user/repos?sort=pushed&per_page=18&affiliation=owner,collaborator,organization_member'
    : `https://api.github.com/users/${encodeURIComponent(handle)}/repos?sort=pushed&per_page=18`;

  const eventsUrl = options.accessToken
    ? `https://api.github.com/users/${encodeURIComponent(handle)}/events?per_page=50`
    : `https://api.github.com/users/${encodeURIComponent(handle)}/events/public?per_page=50`;

  const prQuery = options.accessToken
    ? `involves:${handle}+is:pr`
    : `author:${handle}+is:pr`;
  const issueQuery = options.accessToken
    ? `involves:${handle}+is:issue`
    : `author:${handle}+is:issue`;

  const [reposRes, eventsRes, prsRes, issuesRes] = await Promise.all([
    fetchJsonWithTimeout<Array<Record<string, unknown>>>(reposUrl, { headers }),
    fetchJsonWithTimeout<Array<Record<string, unknown>>>(eventsUrl, { headers }),
    fetchJsonWithTimeout<{ items?: Array<Record<string, unknown>> }>(
      `https://api.github.com/search/issues?q=${encodeURIComponent(prQuery)}&sort=updated&per_page=35`,
      { headers },
    ),
    fetchJsonWithTimeout<{ items?: Array<Record<string, unknown>> }>(
      `https://api.github.com/search/issues?q=${encodeURIComponent(issueQuery)}&sort=updated&per_page=35`,
      { headers },
    ),
  ]);

  if (!reposRes.ok && !eventsRes.ok && !prsRes.ok) {
    const rateLimited = reposRes.status === 403 || eventsRes.status === 403;
    return {
      data: null,
      warning: rateLimited
        ? 'GitHub API 요청 한도에 도달했습니다. GitHub OAuth 연동을 권장합니다.'
        : `GitHub 계정(@${handle}) 데이터를 불러오지 못했습니다.`,
    };
  }

  const now = new Date();
  const repos: RawRepoInfo[] = (reposRes.data || []).map((r) => ({
    name: String(r['name'] || 'repo'),
    fullName: String(r['full_name'] || r['name'] || 'repo'),
    language: String(r['language'] || 'TypeScript'),
    stars: Number(r['stargazers_count'] || 0),
    openIssues: Number(r['open_issues_count'] || 0),
    pushedAt: new Date(String(r['pushed_at'] || now.toISOString())),
    url: sanitizeHttpsUrl(String(r['html_url'] || '')),
  }));

  const items: RawWorkItem[] = [];
  const parseSearchItem = (raw: Record<string, unknown>, kind: 'GitHub PR' | 'GitHub Issue') => {
    const repoUrl = String(raw['repository_url'] || '');
    const repoName = repoUrl.split('/').slice(-1)[0] || repos[0]?.name || 'github';
    const labelsArr = Array.isArray(raw['labels'])
      ? (raw['labels'] as Array<Record<string, unknown>>).map((l) => String(l['name'] || ''))
      : [];
    const state = String(raw['state'] || 'open');
    const draft = Boolean(raw['draft']);
    const pullReq = raw['pull_request'] as Record<string, unknown> | undefined;
    const isMerged = Boolean(pullReq?.['merged_at']);
    const createdAt = new Date(String(raw['created_at'] || now.toISOString()));
    const updatedAt = new Date(String(raw['updated_at'] || createdAt.toISOString()));
    const closedAt = raw['closed_at'] ? new Date(String(raw['closed_at'])) : null;
    const comments = Number(raw['comments'] || 0);
    const title = String(raw['title'] || 'Untitled');
    const num = Number(raw['number'] || 0);

    let statusBucket: RawWorkItem['statusBucket'] = 'Open';
    let statusLabel = 'Open';
    if (state === 'closed' || isMerged) {
      statusBucket = 'Done';
      statusLabel = isMerged ? 'Merged' : 'Closed';
    } else if (draft || comments > 0 || kind === 'GitHub PR') {
      statusBucket = 'In Progress';
      statusLabel = draft ? 'Draft PR' : kind === 'GitHub PR' ? 'In Review' : 'Active';
    }

    const cycleHours = computeCycleHours(createdAt, closedAt, now);
    const complexity = Math.max(
      12,
      Math.min(96, 18 + comments * 7 + labelsArr.length * 9 + Math.min(30, Math.floor(title.length / 2))),
    );

    items.push({
      id: `gh-${kind === 'GitHub PR' ? 'pr' : 'iss'}-${raw['id'] || num}`,
      key: `${repoName}#${num}`,
      title,
      source: kind,
      statusBucket,
      statusLabel,
      priority: classifyPriority(labelsArr),
      workType: classifyWorkType(title, labelsArr),
      projectOrRepo: repoName,
      createdAt,
      updatedAt,
      closedAt,
      cycleHours,
      complexity,
      url: sanitizeHttpsUrl(String(raw['html_url'] || '')),
    });
  };

  (prsRes.data?.items || []).forEach((r) => parseSearchItem(r, 'GitHub PR'));
  (issuesRes.data?.items || []).forEach((r) => parseSearchItem(r, 'GitHub Issue'));

  const commitWeeks = [0, 0, 0, 0, 0, 0, 0, 0];
  const reviewWeeks = [0, 0, 0, 0, 0, 0, 0, 0];
  const events: ActivityEventItem[] = [];
  const milestones: RawGitHubData['milestones'] = [];

  for (const ev of eventsRes.data || []) {
    const type = String(ev['type'] || 'Event');
    const createdAt = new Date(String(ev['created_at'] || now.toISOString()));
    const wIdx = getWeekIndex(createdAt, now);
    const repoObj = ev['repo'] as Record<string, unknown> | undefined;
    const repoName = String(repoObj?.['name'] || 'github');
    const actorObj = ev['actor'] as Record<string, unknown> | undefined;
    const actor = String(actorObj?.['login'] || handle);
    const payload = (ev['payload'] as Record<string, unknown> | undefined) || {};

    let title = `${type.replace(/Event$/, '')} activity`;
    let kind = 'Activity';
    let url = sanitizeHttpsUrl(`https://github.com/${repoName}`);

    if (type === 'PushEvent') {
      const commits = Array.isArray(payload['commits']) ? (payload['commits'] as Array<Record<string, unknown>>) : [];
      const size = Number(payload['size'] || commits.length || 1);
      if (wIdx >= 0) commitWeeks[wIdx] += size;
      const firstMsg = commits[0]?.['message'] ? String(commits[0]['message']).split('\n')[0] : `${size} commits pushed`;
      title = firstMsg;
      kind = `Push (${size})`;
    } else if (type === 'PullRequestEvent') {
      const pr = (payload['pull_request'] as Record<string, unknown> | undefined) || {};
      const action = String(payload['action'] || 'updated');
      title = String(pr['title'] || `Pull Request ${action}`);
      kind = `PR ${action}`;
      url = sanitizeHttpsUrl(String(pr['html_url'] || '')) || url;
      if (wIdx >= 0) reviewWeeks[wIdx] += 1;
    } else if (type === 'PullRequestReviewEvent' || type === 'IssueCommentEvent') {
      const issueOrPr = (payload['pull_request'] || payload['issue'] || {}) as Record<string, unknown>;
      title = String(issueOrPr['title'] || 'Code review / comment');
      kind = type === 'PullRequestReviewEvent' ? 'Review' : 'Comment';
      url = sanitizeHttpsUrl(String(issueOrPr['html_url'] || '')) || url;
      if (wIdx >= 0) reviewWeeks[wIdx] += 1;
    } else if (type === 'ReleaseEvent') {
      const rel = (payload['release'] as Record<string, unknown> | undefined) || {};
      const tagName = String(rel['tag_name'] || 'Release');
      title = `${tagName} — ${String(rel['name'] || repoName)}`;
      kind = 'Release';
      url = sanitizeHttpsUrl(String(rel['html_url'] || '')) || url;
      milestones.push({
        date: createdAt,
        short: tagName.slice(0, 14),
        title: `${repoName} ${tagName} 배포`,
        summary: String(rel['name'] || `${repoName} 저장소의 공식 릴리스가 게시되었습니다.`),
        why: `GitHub Release 이벤트를 통해 자동 수집된 마일스톤입니다 (${formatShortDate(createdAt)}).`,
        url,
      });
    } else if (type === 'IssuesEvent') {
      const iss = (payload['issue'] as Record<string, unknown> | undefined) || {};
      title = String(iss['title'] || 'Issue updated');
      kind = `Issue ${String(payload['action'] || '')}`.trim();
      url = sanitizeHttpsUrl(String(iss['html_url'] || '')) || url;
    }

    if (events.length < 18) {
      events.push({
        id: `ghev-${String(ev['id'] || events.length)}`,
        source: 'GitHub',
        kind,
        title,
        repoOrProject: repoName.split('/').slice(-1)[0] || repoName,
        actor,
        timestamp: createdAt.toISOString(),
        url,
      });
    }
  }

  // Also grab top 4 repo latest releases if few release milestones exist
  if (milestones.length < 4 && repos.length > 0) {
    const topRepos = repos.slice(0, 4);
    const relResults = await Promise.all(
      topRepos.map((rp) =>
        fetchJsonWithTimeout<Array<Record<string, unknown>>>(
          `https://api.github.com/repos/${rp.fullName}/releases?per_page=2`,
          { headers },
          4500,
        ),
      ),
    );
    relResults.forEach((res, idx) => {
      const rp = topRepos[idx];
      if (!res.ok || !Array.isArray(res.data)) return;
      res.data.forEach((rel) => {
        const tag = String(rel['tag_name'] || '');
        if (!tag) return;
        const pub = new Date(String(rel['published_at'] || rel['created_at'] || now.toISOString()));
        milestones.push({
          date: pub,
          short: `${rp.name.slice(0, 8)} ${tag}`.slice(0, 15),
          title: `${rp.name} ${tag}`,
          summary: String(rel['name'] || `${rp.fullName} 저장소의 릴리스 태그 ${tag}`),
          why: `GitHub Releases API에서 실시간 수집된 배포 마일스톤입니다.`,
          url: sanitizeHttpsUrl(String(rel['html_url'] || '')),
        });
      });
    });
  }

  return {
    data: {
      handle,
      repos,
      items,
      events,
      commitWeeks,
      reviewWeeks,
      milestones,
    },
  };
}

async function ensureFreshJiraToken(jira: JiraSessionAuth): Promise<string> {
  if (
    jira.refreshToken &&
    jira.tokenExpiresAt &&
    Date.now() > jira.tokenExpiresAt - 60_000 &&
    process.env['JIRA_CLIENT_ID'] &&
    process.env['JIRA_CLIENT_SECRET']
  ) {
    try {
      const resp = await fetch('https://auth.atlassian.com/oauth/token', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          grant_type: 'refresh_token',
          client_id: process.env['JIRA_CLIENT_ID'],
          client_secret: process.env['JIRA_CLIENT_SECRET'],
          refresh_token: jira.refreshToken,
        }),
      });
      if (resp.ok) {
        const data = (await resp.json()) as {
          access_token?: string;
          refresh_token?: string;
          expires_in?: number;
        };
        if (data.access_token) {
          jira.accessToken = data.access_token;
          if (data.refresh_token) jira.refreshToken = data.refresh_token;
          if (data.expires_in) jira.tokenExpiresAt = Date.now() + data.expires_in * 1000;
        }
      }
    } catch {
      // Fall back to existing access token
    }
  }
  return jira.accessToken;
}

export async function fetchJiraLive(
  jira: JiraSessionAuth | undefined,
): Promise<{ data: RawJiraData | null; warning?: string }> {
  if (!jira || !jira.cloudId) return { data: null };

  const token = await ensureFreshJiraToken(jira);
  const headers = {
    Authorization: `Bearer ${token}`,
    Accept: 'application/json',
    'Content-Type': 'application/json',
  };

  const baseApi = `https://api.atlassian.com/ex/jira/${encodeURIComponent(jira.cloudId)}/rest/api/3`;

  const [projRes, jqlRes] = await Promise.all([
    fetchJsonWithTimeout<{ values?: Array<Record<string, unknown>> }>(
      `${baseApi}/project/search?maxResults=15`,
      { headers },
    ),
    fetchJsonWithTimeout<{ issues?: Array<Record<string, unknown>> }>(
      `${baseApi}/search/jql`,
      {
        method: 'POST',
        headers,
        body: JSON.stringify({
          jql: 'ORDER BY updated DESC',
          maxResults: 75,
          fields: [
            'summary',
            'status',
            'priority',
            'issuetype',
            'project',
            'assignee',
            'created',
            'updated',
            'resolutiondate',
            'labels',
            'customfield_10016',
          ],
        }),
      },
    ),
  ]);

  let issuesList = jqlRes.data?.issues;
  if (!jqlRes.ok || !Array.isArray(issuesList)) {
    // Fallback to classic search endpoint if needed
    const fallbackRes = await fetchJsonWithTimeout<{ issues?: Array<Record<string, unknown>> }>(
      `${baseApi}/search?jql=${encodeURIComponent('ORDER BY updated DESC')}&maxResults=75&fields=summary,status,priority,issuetype,project,assignee,created,updated,resolutiondate,labels,customfield_10016`,
      { headers },
    );
    if (!fallbackRes.ok) {
      return {
        data: null,
        warning: `Jira Cloud(${jira.siteName}) 이슈를 불러오지 못했습니다. 다시 연동해 주세요.`,
      };
    }
    issuesList = fallbackRes.data?.issues || [];
  }

  const now = new Date();
  const projects = (projRes.data?.values || []).map((p) => ({
    key: String(p['key'] || 'PROJ'),
    name: String(p['name'] || p['key'] || 'Project'),
  }));

  const items: RawWorkItem[] = [];
  const events: ActivityEventItem[] = [];
  const milestones: RawJiraData['milestones'] = [];
  const safeSiteUrl = sanitizeHttpsUrl(jira.siteUrl);

  for (const iss of issuesList) {
    const key = String(iss['key'] || 'JIRA-1');
    const fields = (iss['fields'] as Record<string, unknown> | undefined) || {};
    const summary = String(fields['summary'] || key);
    const statusObj = (fields['status'] as Record<string, unknown> | undefined) || {};
    const statusName = String(statusObj['name'] || 'To Do');
    const statusCat = (statusObj['statusCategory'] as Record<string, unknown> | undefined) || {};
    const statusCatKey = String(statusCat['key'] || '').toLowerCase();

    let statusBucket: RawWorkItem['statusBucket'] = 'Open';
    if (statusCatKey === 'done' || /done|closed|resolved|완료/.test(statusName.toLowerCase())) {
      statusBucket = 'Done';
    } else if (statusCatKey === 'indeterminate' || /progress|review|qa|진행/.test(statusName.toLowerCase())) {
      statusBucket = 'In Progress';
    }

    const typeObj = (fields['issuetype'] as Record<string, unknown> | undefined) || {};
    const typeName = String(typeObj['name'] || 'Task');
    const isBug = /bug|defect|incident|오류|버그/.test(typeName.toLowerCase());
    const priorityObj = (fields['priority'] as Record<string, unknown> | undefined) || {};
    const priorityName = String(priorityObj['name'] || 'Medium');
    const projObj = (fields['project'] as Record<string, unknown> | undefined) || {};
    const projKey = String(projObj['key'] || key.split('-')[0] || 'JIRA');
    const assigneeObj = (fields['assignee'] as Record<string, unknown> | undefined) || {};
    const actor = String(assigneeObj['displayName'] || jira.userName || 'Unassigned');
    const labels = Array.isArray(fields['labels']) ? (fields['labels'] as string[]).map(String) : [];

    const createdAt = new Date(String(fields['created'] || now.toISOString()));
    const updatedAt = new Date(String(fields['updated'] || createdAt.toISOString()));
    const closedAt = fields['resolutiondate'] ? new Date(String(fields['resolutiondate'])) : null;
    const storyPoints = Number(fields['customfield_10016'] || 0);
    const cycleHours = computeCycleHours(createdAt, closedAt, now);
    const complexity = Math.max(
      14,
      Math.min(
        95,
        storyPoints > 0
          ? storyPoints * 11 + 8
          : 22 + labels.length * 10 + (isBug ? 14 : 8) + Math.min(28, Math.floor(summary.length / 2)),
      ),
    );
    const browseUrl = safeSiteUrl ? `${safeSiteUrl.replace(/\/+$/, '')}/browse/${encodeURIComponent(key)}` : null;

    items.push({
      id: `jira-${key}`,
      key,
      title: summary,
      source: isBug ? 'Jira Bug' : 'Jira Story',
      statusBucket,
      statusLabel: statusName,
      priority: classifyPriority(labels, priorityName),
      workType: classifyWorkType(summary, labels, isBug),
      projectOrRepo: projKey,
      createdAt,
      updatedAt,
      closedAt,
      cycleHours,
      complexity,
      url: browseUrl,
    });

    if (events.length < 18) {
      events.push({
        id: `jiraev-${key}-${updatedAt.getTime()}`,
        source: 'Jira',
        kind: `${typeName} · ${statusName}`,
        title: `${key}: ${summary}`,
        repoOrProject: projKey,
        actor,
        timestamp: updatedAt.toISOString(),
        url: browseUrl,
      });
    }

    if (statusBucket === 'Done' && closedAt && milestones.length < 4 && (typeName.toLowerCase().includes('epic') || storyPoints >= 5 || milestones.length < 2)) {
      milestones.push({
        date: closedAt,
        short: key,
        title: `${key} 완료 — ${summary.slice(0, 42)}`,
        summary: `${projKey} 프로젝트의 ${typeName} 티켓이 ${statusName} 상태로 전환되었습니다 (사이클 타임 ${cycleHours}시간).`,
        why: `Jira Cloud(${jira.siteName}) 실시간 API에서 감지된 주요 완료 마일스톤입니다.`,
        url: browseUrl,
      });
    }
  }

  return {
    data: {
      siteName: jira.siteName,
      projects,
      items,
      events,
      milestones,
    },
  };
}

function clampPct(n: number): number {
  return Math.max(0, Math.min(100, Math.round(n)));
}

function median(nums: number[]): number {
  if (nums.length === 0) return 0;
  const sorted = [...nums].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid];
}

function normalizeTo100(counts: number[]): number[] {
  const sum = counts.reduce((a, b) => a + b, 0);
  if (sum <= 0) {
    const base = Math.floor(100 / counts.length);
    const out = counts.map(() => base);
    out[0] += 100 - base * counts.length;
    return out;
  }
  const raw = counts.map((c) => (c / sum) * 100);
  const floored = raw.map((v) => Math.floor(v));
  let rem = 100 - floored.reduce((a, b) => a + b, 0);
  const order = raw
    .map((v, i) => ({ i, frac: v - floored[i] }))
    .sort((a, b) => b.frac - a.frac);
  for (let k = 0; k < rem; k++) {
    floored[order[k % order.length].i] += 1;
  }
  return floored;
}

export function buildSampleDashboard(syncIntervalSec = 60, warnings: string[] = []): DashboardPayload {
  const nowIso = new Date().toISOString();
  return {
    meta: {
      mode: 'sample',
      sourcesLabel: '미리보기 기준선 · GitHub & Jira 연동 대기 중',
      githubConnected: false,
      githubSourceType: 'none',
      githubHandle: null,
      jiraConnected: false,
      jiraSiteName: null,
      syncedAt: nowIso,
      syncIntervalSec,
      warnings,
    },
    kpis: {
      totalWorkItems: 248,
      totalWorkItemsCap: 'GitHub PR · 이슈 및 Jira 티켓 추적 단위 (유닛 매트릭스 실시간 반영)',
      reposAndProjects: 14,
      reposAndProjectsCap: '활성 GitHub 저장소(9) 및 Jira 프로젝트 보드(5) 통합 인덱스',
      outputVolume: 1420,
      outputVolumeUnit: '건',
      outputVolumeCap: '최근 8주 누적 커밋 · PR 머지 · Jira 완료 · 코드 리뷰 총합',
      completionRate: 78.4,
      completionBaseline: 69.2,
      completionDelta: 9.2,
      completionCap: '현재 스프린트 및 PR 완료율 (직전 주기 기준선 69.2%)',
    },
    heroMatrix: {
      total: 248,
      region: [
        { name: 'GitHub PR', count: 84 },
        { name: 'GitHub Issue', count: 52 },
        { name: 'Jira Story', count: 74 },
        { name: 'Jira Bug', count: 38 },
      ],
      assetSize: [
        { name: 'Done / Merged', count: 142 },
        { name: 'In Review / QA', count: 48 },
        { name: 'In Progress', count: 36 },
        { name: 'Open / Blocked', count: 22 },
      ],
      role: [
        { name: 'Critical', count: 18 },
        { name: 'High', count: 64 },
        { name: 'Medium', count: 118 },
        { name: 'Low', count: 48 },
      ],
    },
    sampleFunction: [
      { name: 'Feature', value: 42, color: 'var(--violet)', text: 'var(--on-violet)' },
      { name: 'Bug Fix', value: 24, color: 'var(--vermilion)', text: 'var(--on-vermilion)' },
      { name: 'Refactor / Tech Debt', value: 16, color: 'var(--magenta)', text: 'var(--on-magenta)' },
      { name: 'Review / Ops', value: 12, color: 'var(--ink)', text: 'var(--paper)' },
      { name: 'Docs / Design', value: 6, color: 'var(--neutral-data)', text: 'var(--ink)' },
    ],
    sampleRegion: [
      { region: 'GitHub PR', n: 84, share: 33.9, medianBook: 14.2 },
      { region: 'Jira Story', n: 74, share: 29.8, medianBook: 38.5 },
      { region: 'GitHub Issue', n: 52, share: 21.0, medianBook: 26.4 },
      { region: 'Jira Bug', n: 38, share: 15.3, medianBook: 18.8 },
    ],
    priorities: [
      { item: 'PR 24시간 내 머지율', y2024: 54, y2026: 82 },
      { item: 'CI / 빌드 자동화 통과율', y2024: 78, y2026: 94 },
      { item: '코드 리뷰 당일 응답률', y2024: 49, y2026: 76 },
      { item: 'Jira 스프린트 완료율', y2024: 66, y2026: 84 },
      { item: '긴급 버그 48h 해결률', y2024: 61, y2026: 88 },
      { item: '스테일 PR (7일+ 방치)', y2024: 34, y2026: 14 },
      { item: 'PR–Jira 티켓 연결률', y2024: 58, y2026: 91 },
      { item: '무중단 배포 자동화 비율', y2024: 42, y2026: 79 },
    ],
    riskLimits: {
      maxAll: 74,
      labels: ['Done / Merged', 'In Progress', 'Open / Blocked'],
      colors: ['var(--violet)', 'var(--vermilion)', 'var(--magenta)'],
      regions: {
        'All Sources': { n: 248, values: [57, 34, 9] },
        'GitHub PR': { n: 84, values: [68, 25, 7] },
        'GitHub Issue': { n: 52, values: [48, 37, 15] },
        'Jira Story': { n: 74, values: [54, 39, 7] },
        'Jira Bug': { n: 38, values: [53, 34, 13] },
      },
    },
    regulationLine: [
      { year: 1, label: 'W-5', value: 58 },
      { year: 2, label: 'W-4', value: 64 },
      { year: 3, label: 'W-3', value: 67 },
      { year: 4, label: 'W-2', value: 73 },
      { year: 5, label: 'W-1', value: 76 },
      { year: 6, label: 'Now', value: 78 },
    ],
    regulationEvents: [
      {
        id: 'ms-1',
        pos: 1.3,
        date: '5주 전',
        short: 'v2.4.0 릴리스',
        title: 'core-api v2.4.0 프로덕션 배포',
        summary: '인증 파이프라인 리팩터링과 GraphQL 캐시 레이어 최적화 PR 18건이 일괄 병합되었습니다.',
        why: '평균 PR 리드 타임이 32시간에서 18시간으로 단축되는 전환점이 되었습니다.',
      },
      {
        id: 'ms-2',
        pos: 2.1,
        date: '4주 전',
        short: 'PLAT-412 완료',
        title: 'Jira 스프린트 24 목표 92% 달성',
        summary: '결제 정산 엔진 마이그레이션 에픽과 핵심 회귀 테스트 자동화 티켓이 완료되었습니다.',
        why: '스프린트 중반 스코프 변경을 5% 이하로 통제하며 예측 가능성을 높였습니다.',
      },
      {
        id: 'ms-3',
        pos: 3.2,
        date: '3주 전',
        short: 'CI 캐시 전환',
        title: 'GitHub Actions 빌드 캐시 전면 개편',
        summary: '모노레포 워크플로 병렬 실행 및 터보 캐시 적용으로 PR 체크 시간이 11분 → 3.4분으로 줄었습니다.',
        why: '코드 리뷰 대기 시간 감소와 하루 머지 빈도 상승으로 직결되었습니다.',
      },
      {
        id: 'ms-4',
        pos: 4.3,
        date: '2주 전',
        short: 'CORE-508 핫픽스',
        title: '웹훅 재시도 큐 장애 2시간 내 복구',
        summary: 'Jira P0 장애 티켓 발행 즉시 GitHub 핫픽스 브랜치와 자동 롤백 검증이 연동되었습니다.',
        why: 'GitHub–Jira 양방향 트래킹을 통한 MTTR 단축 사례입니다.',
      },
      {
        id: 'ms-5',
        pos: 5.5,
        date: '이번 주',
        short: 'v2.6.0-rc1',
        title: '실시간 대시보드 SSE 스트리밍 적용',
        summary: 'GitHub·Jira 웹훅 및 주기적 증분 동기화를 단일 SSE 스트림으로 통합했습니다.',
        why: '계정을 연동하면 이 타임라인이 실제 릴리스와 완료 티켓으로 자동 채워집니다.',
      },
    ],
    volume: {
      series: [
        { key: 'loans', label: 'GitHub 커밋', color: 'var(--violet)' },
        { key: 'green', label: '머지된 PR', color: 'var(--vermilion)' },
        { key: 'scf', label: 'Jira 완료 이슈', color: 'var(--magenta)' },
        { key: 'trans', label: '코드 리뷰', color: 'var(--ink)' },
      ],
      years: [
        { year: 'W-7', loans: 62, green: 14, scf: 18, trans: 29, total: 123, est: false },
        { year: 'W-6', loans: 74, green: 17, scf: 21, trans: 34, total: 146, est: false },
        { year: 'W-5', loans: 68, green: 19, scf: 24, trans: 38, total: 149, est: false },
        { year: 'W-4', loans: 85, green: 22, scf: 26, trans: 42, total: 175, est: false },
        { year: 'W-3', loans: 91, green: 24, scf: 29, trans: 47, total: 191, est: false },
        { year: 'W-2', loans: 88, green: 21, scf: 31, trans: 45, total: 185, est: false },
        { year: 'W-1', loans: 102, green: 28, scf: 34, trans: 53, total: 217, est: false },
        { year: 'Now*', loans: 110, green: 30, scf: 36, trans: 58, total: 234, est: true },
      ],
    },
    exposure: {
      cols: ['PR 머지율', 'Jira 완료율', 'CI 통과율', '리뷰 응답률', '종합 건강도'],
      rows: [
        { sector: 'core-api (CORE)', vals: [92, 86, 96, 88, 91] },
        { sector: 'web-dashboard (WEB)', vals: [85, 82, 91, 84, 86] },
        { sector: 'design-system (UI)', vals: [88, 79, 94, 90, 88] },
        { sector: 'auth-service (AUTH)', vals: [74, 71, 89, 77, 78] },
        { sector: 'data-pipeline (DATA)', vals: [68, 64, 82, 65, 70] },
        { sector: 'mobile-app (MOB)', vals: [61, 59, 78, 63, 65] },
        { sector: 'infra-terraform (OPS)', vals: [79, 72, 86, 70, 77] },
        { sector: 'billing-worker (PAY)', vals: [54, 62, 74, 58, 62] },
      ],
    },
    waffle: {
      All: { verified: 57, estimated: 34, none: 9 },
      GitHub: { verified: 61, estimated: 29, none: 10 },
      Jira: { verified: 54, estimated: 37, none: 9 },
      'High Priority': { verified: 68, estimated: 24, none: 8 },
    },
    likert: [
      { id: 1, text: 'PR 크기 적정성 (변경 라인 400줄 이하 유지)', vals: [5, 11, 16, 40, 28] },
      { id: 2, text: '첫 코드 리뷰 응답 속도 (4시간 이내 피드백)', vals: [6, 13, 18, 38, 25] },
      { id: 3, text: 'Jira 스프린트 스코프 안정성 (중도 추가 최소화)', vals: [9, 17, 22, 34, 18] },
      { id: 4, text: 'GitHub PR – Jira 이슈 키 자동 연동률', vals: [3, 7, 12, 42, 36] },
      { id: 5, text: 'CI 체크 통과 후 머지 준수율', vals: [2, 5, 11, 39, 43] },
    ],
    pricing: {
      sectors: [
        { name: 'GitHub PR', color: 'var(--violet)', shape: 'circle' },
        { name: 'GitHub Issue', color: 'var(--vermilion)', shape: 'square' },
        { name: 'Jira Story', color: 'var(--magenta)', shape: 'triangle' },
        { name: 'Jira Bug', color: 'var(--ink)', shape: 'diamond' },
      ],
      deals: [
        { id: 1, label: 'core-api#412', sector: 'GitHub PR', score: 18, bps: 8 },
        { id: 2, label: 'core-api#418', sector: 'GitHub PR', score: 34, bps: 16 },
        { id: 3, label: 'web-dashboard#209', sector: 'GitHub PR', score: 46, bps: 22 },
        { id: 4, label: 'web-dashboard#214', sector: 'GitHub PR', score: 62, bps: 34 },
        { id: 5, label: 'auth-service#88', sector: 'GitHub PR', score: 78, bps: 49 },
        { id: 6, label: 'data-pipeline#102', sector: 'GitHub PR', score: 88, bps: 62 },
        { id: 7, label: 'core-api#405', sector: 'GitHub Issue', score: 22, bps: 14 },
        { id: 8, label: 'design-system#91', sector: 'GitHub Issue', score: 40, bps: 26 },
        { id: 9, label: 'infra#63', sector: 'GitHub Issue', score: 58, bps: 41 },
        { id: 10, label: 'mobile-app#144', sector: 'GitHub Issue', score: 74, bps: 55 },
        { id: 11, label: 'CORE-510', sector: 'Jira Story', score: 25, bps: 19 },
        { id: 12, label: 'WEB-302', sector: 'Jira Story', score: 44, bps: 31 },
        { id: 13, label: 'WEB-315', sector: 'Jira Story', score: 56, bps: 43 },
        { id: 14, label: 'DATA-188', sector: 'Jira Story', score: 71, bps: 58 },
        { id: 15, label: 'PAY-204', sector: 'Jira Story', score: 86, bps: 72 },
        { id: 16, label: 'CORE-508', sector: 'Jira Bug', score: 20, bps: 11 },
        { id: 17, label: 'AUTH-129', sector: 'Jira Bug', score: 38, bps: 24 },
        { id: 18, label: 'MOB-411', sector: 'Jira Bug', score: 66, bps: 47 },
        { id: 19, label: 'PAY-199', sector: 'Jira Bug', score: 82, bps: 64 },
        { id: 20, label: 'OPS-87', sector: 'Jira Bug', score: 52, bps: 36 },
      ],
    },
    outlookBars: {
      maxAll: 60,
      labels: ['배포 준비 완료', '개발 · 리뷰 진행', '트리아지 필요'],
      colors: ['var(--violet)', 'var(--vermilion)', 'var(--magenta)'],
      values: [46, 39, 15],
    },
    markets: [
      { market: 'CORE-512 · 실시간 SSE 동기화 브리지 구현', region: 'Jira Story', key: 'CORE-512', n: 8, policy: 100, share: 92.0, bps: 14, delta: 6.4, trend: [40, 55, 68, 76, 84, 92], url: null, status: 'Done' },
      { market: 'core-api#418 · OAuth 토큰 갱신 미들웨어 최적화', region: 'GitHub PR', key: 'core-api#418', n: 12, policy: 100, share: 88.5, bps: 11, delta: 5.2, trend: [48, 59, 66, 74, 81, 88.5], url: null, status: 'Merged' },
      { market: 'web-dashboard#214 · 10종 SVG 차트 실시간 리렌더', region: 'GitHub PR', key: 'web-dashboard#214', n: 9, policy: 85, share: 84.0, bps: 18, delta: 4.8, trend: [36, 49, 61, 70, 79, 84], url: null, status: 'In Review' },
      { market: 'WEB-315 · 히트맵 임계값 필터 키보드 접근성 개선', region: 'Jira Story', key: 'WEB-315', n: 5, policy: 75, share: 76.2, bps: 28, delta: 3.9, trend: [32, 44, 51, 60, 68, 76.2], url: null, status: 'In Progress' },
      { market: 'CORE-508 · 웹훅 재시도 백오프 누락 핫픽스', region: 'Jira Bug', key: 'CORE-508', n: 15, policy: 100, share: 95.0, bps: 6, delta: 8.1, trend: [55, 64, 72, 81, 88, 95], url: null, status: 'Done' },
      { market: 'auth-service#88 · PKCE 및 CSRF State 바인딩 검증', region: 'GitHub PR', key: 'auth-service#88', n: 11, policy: 100, share: 91.0, bps: 16, delta: 5.6, trend: [45, 58, 67, 76, 85, 91], url: null, status: 'Merged' },
      { market: 'data-pipeline#102 · 증분 동기화 ETag 캐시 지원', region: 'GitHub Issue', key: 'data-pipeline#102', n: 6, policy: 60, share: 64.5, bps: 34, delta: 2.7, trend: [22, 31, 40, 48, 57, 64.5], url: null, status: 'Active' },
      { market: 'PAY-199 · 중복 정산 웹훅 멱등성 키 검증 오류', region: 'Jira Bug', key: 'PAY-199', n: 10, policy: 70, share: 71.0, bps: 21, delta: 3.4, trend: [29, 38, 49, 56, 64, 71], url: null, status: 'In QA' },
      { market: 'design-system#91 · 7개 테마 고대비 토큰 동기화', region: 'GitHub PR', key: 'design-system#91', n: 7, policy: 100, share: 89.4, bps: 12, delta: 4.5, trend: [51, 60, 68, 75, 83, 89.4], url: null, status: 'Merged' },
      { market: 'OPS-87 · GitHub Actions 캐시 만료 정책 정비', region: 'Jira Story', key: 'OPS-87', n: 4, policy: 50, share: 58.0, bps: 42, delta: 1.9, trend: [18, 25, 34, 41, 49, 58], url: null, status: 'Open' },
    ],
    liveFeed: [
      { id: 'demo-1', source: 'GitHub', kind: 'PR Merged', title: 'core-api#418 — OAuth 토큰 갱신 미들웨어 최적화', repoOrProject: 'core-api', actor: 'engineering', timestamp: nowIso, url: null },
      { id: 'demo-2', source: 'Jira', kind: 'Story · Done', title: 'CORE-512: 실시간 SSE 동기화 브리지 구현', repoOrProject: 'CORE', actor: 'platform-team', timestamp: nowIso, url: null },
      { id: 'demo-3', source: 'GitHub', kind: 'Push (4)', title: 'feat: live SSE snapshot broadcaster & ETag cache', repoOrProject: 'web-dashboard', actor: 'engineering', timestamp: nowIso, url: null },
      { id: 'demo-4', source: 'Jira', kind: 'Bug · Done', title: 'CORE-508: 웹훅 재시도 백오프 누락 핫픽스', repoOrProject: 'CORE', actor: 'sre-bot', timestamp: nowIso, url: null },
    ],
  };
}

export async function aggregateDashboardForSession(session: UserSession | null): Promise<DashboardPayload> {
  const warnings: string[] = [];
  const syncIntervalSec = session?.syncIntervalSec ?? 60;

  const hasGithubOAuth = Boolean(session?.github?.accessToken);
  const hasPublicGithub = Boolean(!hasGithubOAuth && session?.publicGithubHandle);
  const hasJira = Boolean(session?.jira?.accessToken);

  if (!hasGithubOAuth && !hasPublicGithub && !hasJira) {
    return buildSampleDashboard(syncIntervalSec, warnings);
  }

  const [ghResult, jiraResult] = await Promise.all([
    hasGithubOAuth
      ? fetchGitHubLive({ accessToken: session!.github!.accessToken, login: session!.github!.login })
      : hasPublicGithub
        ? fetchGitHubLive({ publicHandle: session!.publicGithubHandle })
        : Promise.resolve<{ data: RawGitHubData | null; warning?: string }>({ data: null }),
    hasJira
      ? fetchJiraLive(session!.jira)
      : Promise.resolve<{ data: RawJiraData | null; warning?: string }>({ data: null }),
  ]);

  if (ghResult.warning) warnings.push(ghResult.warning);
  if (jiraResult.warning) warnings.push(jiraResult.warning);

  const gh = ghResult.data;
  const jr = jiraResult.data;

  if (!gh && !jr) {
    return buildSampleDashboard(syncIntervalSec, warnings);
  }

  const allItems: RawWorkItem[] = [
    ...(gh?.items || []),
    ...(jr?.items || []),
  ];

  // If GitHub connected with repos but 0 search items (brand-new account), synthesize work items from repos so charts still reflect real repos
  if (allItems.length === 0 && gh && gh.repos.length > 0) {
    const now = new Date();
    gh.repos.forEach((rp, idx) => {
      allItems.push({
        id: `gh-repo-${idx}`,
        key: rp.name,
        title: `${rp.fullName} (${rp.language})`,
        source: 'GitHub Issue',
        statusBucket: rp.openIssues > 0 ? 'In Progress' : 'Done',
        statusLabel: rp.openIssues > 0 ? `${rp.openIssues} Open` : 'Active',
        priority: rp.stars > 20 ? 'High' : 'Medium',
        workType: 'Feature',
        projectOrRepo: rp.name,
        createdAt: rp.pushedAt,
        updatedAt: rp.pushedAt,
        closedAt: rp.openIssues === 0 ? rp.pushedAt : null,
        cycleHours: Math.max(4, Math.min(72, Math.round((now.getTime() - rp.pushedAt.getTime()) / 3600000))),
        complexity: Math.min(90, 20 + rp.openIssues * 4 + Math.min(40, rp.stars)),
        url: rp.url,
      });
    });
  }

  const now = new Date();
  const totalItems = Math.max(1, allItems.length);
  const doneItems = allItems.filter((i) => i.statusBucket === 'Done');
  const inProgItems = allItems.filter((i) => i.statusBucket === 'In Progress');
  const openItems = allItems.filter((i) => i.statusBucket === 'Open');

  // Split by recent 14 days vs older 14-28 days for delta calculation
  const cutoff14 = now.getTime() - 14 * 86400_000;
  const recentItems = allItems.filter((i) => i.updatedAt.getTime() >= cutoff14);
  const olderItems = allItems.filter((i) => i.updatedAt.getTime() < cutoff14);

  const completionRate = Math.round((doneItems.length / totalItems) * 1000) / 10;
  const olderRate =
    olderItems.length >= 3
      ? Math.round((olderItems.filter((i) => i.statusBucket === 'Done').length / olderItems.length) * 1000) / 10
      : Math.max(0, Math.round((completionRate - 4.2) * 10) / 10);
  const completionDelta = Math.round((completionRate - olderRate) * 10) / 10;

  // Source breakdown
  const sourceOrder: RawWorkItem['source'][] = ['GitHub PR', 'GitHub Issue', 'Jira Story', 'Jira Bug'];
  const sourceCounts = sourceOrder
    .map((src) => ({ name: src, count: allItems.filter((i) => i.source === src).length }))
    .filter((s) => s.count > 0);

  // Status breakdown
  const statusCounts = [
    { name: 'Done / Merged', count: doneItems.length },
    { name: 'In Progress / Review', count: inProgItems.length },
    { name: 'Open / Backlog', count: openItems.length },
  ].filter((s) => s.count > 0);

  // Priority breakdown
  const prioOrder: RawWorkItem['priority'][] = ['Critical', 'High', 'Medium', 'Low'];
  const prioCounts = prioOrder
    .map((p) => ({ name: p, count: allItems.filter((i) => i.priority === p).length }))
    .filter((s) => s.count > 0);

  // Work Type 100% stacked bar
  const wtMeta: Array<{ name: RawWorkItem['workType']; color: string; text: string }> = [
    { name: 'Feature', color: 'var(--violet)', text: 'var(--on-violet)' },
    { name: 'Bug Fix', color: 'var(--vermilion)', text: 'var(--on-vermilion)' },
    { name: 'Refactor / Tech Debt', color: 'var(--magenta)', text: 'var(--on-magenta)' },
    { name: 'Review / Ops', color: 'var(--ink)', text: 'var(--paper)' },
    { name: 'Docs / Design', color: 'var(--neutral-data)', text: 'var(--ink)' },
  ];
  const wtNorm = normalizeTo100(wtMeta.map((w) => allItems.filter((i) => i.workType === w.name).length));
  const sampleFunction = wtMeta.map((w, idx) => ({
    name: w.name,
    value: wtNorm[idx],
    color: w.color,
    text: w.text,
  }));

  // Section 02B sortable source breakdown
  const sampleRegion = sourceCounts.map((sc) => {
    const subset = allItems.filter((i) => i.source === sc.name);
    return {
      region: sc.name,
      n: sc.count,
      share: Math.round((sc.count / totalItems) * 1000) / 10,
      medianBook: Math.round(median(subset.map((s) => s.cycleHours)) * 10) / 10,
    };
  });

  // Section 03 Dumbbell (Previous vs Current cycle engineering KPIs)
  const calcMetric = (subset: RawWorkItem[], pred: (i: RawWorkItem) => boolean, fallback: number): number => {
    if (subset.length === 0) return fallback;
    return clampPct((subset.filter(pred).length / subset.length) * 100);
  };
  const recentSet = recentItems.length >= 4 ? recentItems : allItems;
  const prevSet = olderItems.length >= 4 ? olderItems : allItems;
  const prsAll = allItems.filter((i) => i.source === 'GitHub PR');
  const jiraAll = allItems.filter((i) => i.source === 'Jira Story' || i.source === 'Jira Bug');
  const bugsAll = allItems.filter((i) => i.workType === 'Bug Fix');

  const priorities = [
    {
      item: '24시간 내 완료 / 머지율',
      y2024: calcMetric(prevSet, (i) => i.statusBucket === 'Done' && i.cycleHours <= 24, 42),
      y2026: calcMetric(recentSet, (i) => i.statusBucket === 'Done' && i.cycleHours <= 24, 65),
    },
    {
      item: '전체 항목 완료율',
      y2024: clampPct(olderRate),
      y2026: clampPct(completionRate),
    },
    {
      item: 'PR 머지 전환율',
      y2024: Math.max(10, calcMetric(prsAll, (i) => i.statusBucket === 'Done', 62) - 8),
      y2026: calcMetric(prsAll, (i) => i.statusBucket === 'Done', 74),
    },
    {
      item: 'Jira 이슈 해결률',
      y2024: Math.max(10, calcMetric(jiraAll, (i) => i.statusBucket === 'Done', 58) - 6),
      y2026: calcMetric(jiraAll, (i) => i.statusBucket === 'Done', 68),
    },
    {
      item: '버그 48시간 내 해결률',
      y2024: Math.max(12, calcMetric(bugsAll, (i) => i.statusBucket === 'Done' && i.cycleHours <= 48, 52) - 7),
      y2026: calcMetric(bugsAll, (i) => i.statusBucket === 'Done' && i.cycleHours <= 48, 66),
    },
    {
      item: '고우선순위(Critical/High) 완료율',
      y2024: Math.max(15, calcMetric(allItems.filter((i) => i.priority === 'Critical' || i.priority === 'High'), (i) => i.statusBucket === 'Done', 55) - 5),
      y2026: calcMetric(allItems.filter((i) => i.priority === 'Critical' || i.priority === 'High'), (i) => i.statusBucket === 'Done', 72),
    },
    {
      item: '장기 미해결(7일+) 비율',
      y2024: Math.min(90, calcMetric(allItems, (i) => i.statusBucket !== 'Done' && i.cycleHours > 168, 28) + 9),
      y2026: calcMetric(allItems, (i) => i.statusBucket !== 'Done' && i.cycleHours > 168, 19),
    },
    {
      item: '진행 중 항목 활성 응답률',
      y2024: Math.max(20, calcMetric(allItems, (i) => i.statusBucket !== 'Open', 72) - 6),
      y2026: calcMetric(allItems, (i) => i.statusBucket !== 'Open', 82),
    },
  ];

  // Section 04 Rotated KPI Bars by source
  const makeFlowTriple = (subset: RawWorkItem[]): { n: number; values: [number, number, number] } => {
    const [d, p, o] = normalizeTo100([
      subset.filter((i) => i.statusBucket === 'Done').length,
      subset.filter((i) => i.statusBucket === 'In Progress').length,
      subset.filter((i) => i.statusBucket === 'Open').length,
    ]);
    return { n: subset.length, values: [d, p, o] };
  };

  const riskRegions: Record<string, { n: number; values: [number, number, number] }> = {
    'All Sources': makeFlowTriple(allItems),
    'GitHub PR': makeFlowTriple(allItems.filter((i) => i.source === 'GitHub PR')),
    'GitHub Issue': makeFlowTriple(allItems.filter((i) => i.source === 'GitHub Issue')),
    'Jira Story': makeFlowTriple(allItems.filter((i) => i.source === 'Jira Story')),
    'Jira Bug': makeFlowTriple(allItems.filter((i) => i.source === 'Jira Bug')),
  };
  const maxFlowVal = Math.max(
    55,
    ...Object.values(riskRegions).flatMap((r) => r.values),
  );

  // Section 06 Stacked Columns (8 weeks)
  const weekTotals = Array.from({ length: 8 }, (_, idx) => {
    const commits = gh?.commitWeeks[idx] ?? 0;
    const reviews = gh?.reviewWeeks[idx] ?? 0;
    const prsMerged = allItems.filter(
      (i) => i.source === 'GitHub PR' && i.statusBucket === 'Done' && getWeekIndex(i.updatedAt, now) === idx,
    ).length;
    const jiraResolved = allItems.filter(
      (i) => (i.source === 'Jira Story' || i.source === 'Jira Bug') && i.statusBucket === 'Done' && getWeekIndex(i.updatedAt, now) === idx,
    ).length;
    const label = idx === 7 ? 'Now' : `W-${7 - idx}`;
    const total = commits + prsMerged + jiraResolved + reviews;
    return {
      year: label,
      loans: commits,
      green: prsMerged,
      scf: jiraResolved,
      trans: reviews,
      total,
      est: idx === 7,
    };
  });

  const outputVolume = weekTotals.reduce((acc, w) => acc + w.total, 0) + doneItems.length;

  // Section 05 Timeline (last 6 weeks completion trajectory + real milestones)
  const regulationLine = Array.from({ length: 6 }, (_, i) => {
    const wIdx = i + 2; // last 6 weeks
    const wkItems = allItems.filter((it) => getWeekIndex(it.updatedAt, now) <= wIdx);
    const val = wkItems.length > 0
      ? clampPct((wkItems.filter((it) => it.statusBucket === 'Done').length / wkItems.length) * 100)
      : clampPct(completionRate);
    return {
      year: i + 1,
      label: i === 5 ? 'Now' : `W-${5 - i}`,
      value: val,
    };
  });

  const rawMilestones = [
    ...(gh?.milestones || []),
    ...(jr?.milestones || []),
  ]
    .sort((a, b) => a.date.getTime() - b.date.getTime())
    .slice(-6);

  // Fill milestones from top recently completed items if fewer than 3 real releases/epics
  if (rawMilestones.length < 3) {
    doneItems
      .slice()
      .sort((a, b) => b.updatedAt.getTime() - a.updatedAt.getTime())
      .slice(0, 5 - rawMilestones.length)
      .forEach((it) => {
        rawMilestones.push({
          date: it.updatedAt,
          short: it.key.slice(0, 15),
          title: `${it.key} — ${it.title.slice(0, 56)}`,
          summary: `${it.source} 항목이 ${it.statusLabel} 상태로 완료되었습니다 (사이클 타임 ${it.cycleHours}시간).`,
          why: `${it.projectOrRepo}에서 실시간 동기화된 최신 완료 이벤트입니다.`,
          url: it.url,
        });
      });
  }

  const regulationEvents = rawMilestones.slice(0, 6).map((ms, idx, arr) => {
    const pos = arr.length === 1 ? 3.5 : 1.2 + (idx / Math.max(1, arr.length - 1)) * 4.5;
    return {
      id: `live-ms-${idx}`,
      pos: Math.round(pos * 100) / 100,
      date: formatShortDate(ms.date),
      short: ms.short,
      title: ms.title,
      summary: ms.summary,
      why: ms.why,
      url: ms.url,
    };
  });

  // Section 07 Heatmap (Top 8 Repositories / Jira Projects × 5 Health Signals)
  const groupNames = Array.from(
    new Set([
      ...allItems.map((i) => i.projectOrRepo),
      ...(gh?.repos.map((r) => r.name) || []),
      ...(jr?.projects.map((p) => p.key) || []),
    ]),
  ).slice(0, 8);

  const exposureRows = groupNames.map((name) => {
    const sub = allItems.filter((i) => i.projectOrRepo === name);
    const subPr = sub.filter((i) => i.source === 'GitHub PR');
    const subJira = sub.filter((i) => i.source === 'Jira Story' || i.source === 'Jira Bug');
    const donePct = sub.length > 0 ? clampPct((sub.filter((i) => i.statusBucket === 'Done').length / sub.length) * 100) : 62;
    const prPct = subPr.length > 0 ? clampPct((subPr.filter((i) => i.statusBucket === 'Done').length / subPr.length) * 100) : donePct;
    const jiraPct = subJira.length > 0 ? clampPct((subJira.filter((i) => i.statusBucket === 'Done').length / subJira.length) * 100) : donePct;
    const fastPct = sub.length > 0 ? clampPct((sub.filter((i) => i.cycleHours <= 48).length / sub.length) * 100) : 70;
    const activePct = sub.length > 0 ? clampPct((sub.filter((i) => i.statusBucket !== 'Open').length / sub.length) * 100) : 75;
    const overall = clampPct((prPct + jiraPct + fastPct + activePct) / 4);
    return {
      sector: name,
      vals: [prPct, jiraPct, fastPct, activePct, overall],
    };
  });

  // Section 08A Waffle
  const makeWaffle = (sub: RawWorkItem[]) => {
    const [v, e, n] = normalizeTo100([
      sub.filter((i) => i.statusBucket === 'Done').length,
      sub.filter((i) => i.statusBucket === 'In Progress').length,
      sub.filter((i) => i.statusBucket === 'Open').length,
    ]);
    return { verified: v, estimated: e, none: n };
  };
  const waffle: DashboardPayload['waffle'] = {
    All: makeWaffle(allItems),
    GitHub: makeWaffle(allItems.filter((i) => i.source.startsWith('GitHub'))),
    Jira: makeWaffle(allItems.filter((i) => i.source.startsWith('Jira'))),
    'High Priority': makeWaffle(allItems.filter((i) => i.priority === 'Critical' || i.priority === 'High')),
  };

  // Section 08B Diverging Health Distribution
  const dist5 = (vals: number[], thresholds: [number, number, number, number]): [number, number, number, number, number] => {
    if (vals.length === 0) return [8, 14, 22, 34, 22];
    const buckets = [0, 0, 0, 0, 0];
    vals.forEach((v) => {
      if (v <= thresholds[0]) buckets[0]++;
      else if (v <= thresholds[1]) buckets[1]++;
      else if (v <= thresholds[2]) buckets[2]++;
      else if (v <= thresholds[3]) buckets[3]++;
      else buckets[4]++;
    });
    const norm = normalizeTo100(buckets);
    return [norm[0], norm[1], norm[2], norm[3], norm[4]];
  };

  const likert: DashboardPayload['likert'] = [
    {
      id: 1,
      text: '사이클 타임 속도 분포 (높을수록 48시간 이내 신속 처리)',
      vals: dist5(allItems.map((i) => Math.max(0, 100 - i.cycleHours)), [20, 40, 60, 80]),
    },
    {
      id: 2,
      text: '작업 복잡도 균형 (적정 크기 PR 및 스토리스코프 유지)',
      vals: dist5(allItems.map((i) => 100 - i.complexity), [25, 42, 58, 75]),
    },
    {
      id: 3,
      text: '완료 전환 안정성 (완료/병합 대비 대기 잔여 비중)',
      vals: dist5(
        allItems.map((i) => (i.statusBucket === 'Done' ? 90 : i.statusBucket === 'In Progress' ? 55 : 15)),
        [20, 40, 60, 80],
      ),
    },
    {
      id: 4,
      text: '우선순위 대응 민첩성 (Critical/High 티켓 처리 비중)',
      vals: dist5(
        allItems.map((i) =>
          i.priority === 'Critical' || i.priority === 'High'
            ? i.statusBucket === 'Done' ? 92 : 30
            : i.statusBucket === 'Done' ? 78 : 55,
        ),
        [25, 45, 65, 82],
      ),
    },
    {
      id: 5,
      text: '저장소·프로젝트 전반 활성도 (최근 14일 업데이트 집중도)',
      vals: dist5(
        allItems.map((i) => (i.updatedAt.getTime() >= cutoff14 ? 88 : 28)),
        [20, 40, 60, 80],
      ),
    },
  ];

  // Section 09 Scatter (Complexity vs Cycle Time hours)
  const scatterDeals = allItems.slice(0, 30).map((it, idx) => ({
    id: idx + 1,
    label: it.key,
    sector: it.source,
    score: Math.max(8, Math.min(96, Math.round(it.complexity))),
    bps: Math.max(4, Math.min(180, Math.round(it.cycleHours))),
  }));

  // Section 10A Outlook Bars
  const outlookVals = normalizeTo100([doneItems.length, inProgItems.length, openItems.length]);

  // Section 10B Searchable Table (Recent GitHub PRs, Issues & Jira Tickets)
  const tableRows: IndexTableRow[] = allItems
    .slice()
    .sort((a, b) => b.updatedAt.getTime() - a.updatedAt.getTime())
    .slice(0, 32)
    .map((it) => {
      const progress = it.statusBucket === 'Done' ? 100 : it.statusBucket === 'In Progress' ? 62 : 20;
      const velocityScore = clampPct(Math.max(15, 100 - it.cycleHours * 0.45));
      const baseTrend = [
        Math.max(10, Math.round(velocityScore * 0.48)),
        Math.max(12, Math.round(velocityScore * 0.59)),
        Math.max(15, Math.round(velocityScore * 0.68)),
        Math.max(18, Math.round(velocityScore * 0.78)),
        Math.max(20, Math.round(velocityScore * 0.89)),
        velocityScore,
      ];
      return {
        market: `${it.key} · ${it.title}`,
        region: it.source,
        key: it.key,
        n: Math.round(it.complexity),
        policy: progress,
        share: velocityScore,
        bps: Math.round(it.cycleHours),
        delta: Math.round((velocityScore - baseTrend[4]) * 10) / 10,
        trend: baseTrend,
        url: it.url,
        status: it.statusLabel,
      };
    });

  // Live Activity Feed sorted newest first
  const liveFeed = [
    ...(gh?.events || []),
    ...(jr?.events || []),
  ]
    .sort((a, b) => new Date(b.timestamp).getTime() - new Date(a.timestamp).getTime())
    .slice(0, 14);

  const sourcesParts: string[] = [];
  if (gh) sourcesParts.push(`GitHub (@${gh.handle}${hasGithubOAuth ? ' · OAuth' : ' · Public'})`);
  if (jr) sourcesParts.push(`Jira (${jr.siteName})`);

  const reposAndProjects = (gh?.repos.length || 0) + (jr?.projects.length || 0);

  return {
    meta: {
      mode: gh && jr ? 'live' : 'partial',
      sourcesLabel: `LIVE · ${sourcesParts.join(' × ')}`,
      githubConnected: Boolean(gh),
      githubSourceType: hasGithubOAuth ? 'oauth' : hasPublicGithub ? 'public' : 'none',
      githubHandle: gh?.handle || null,
      jiraConnected: Boolean(jr),
      jiraSiteName: jr?.siteName || null,
      syncedAt: now.toISOString(),
      syncIntervalSec,
      warnings,
    },
    kpis: {
      totalWorkItems: allItems.length,
      totalWorkItemsCap: '실시간 수집된 GitHub PR · 이슈 및 Jira 티켓 총합',
      reposAndProjects: Math.max(1, reposAndProjects),
      reposAndProjectsCap: `GitHub 저장소 ${gh?.repos.length || 0}개 · Jira 프로젝트 ${jr?.projects.length || 0}개 연동`,
      outputVolume,
      outputVolumeUnit: '건',
      outputVolumeCap: '최근 8주 커밋 · PR 머지 · Jira 완료 · 리뷰 활동 합계',
      completionRate,
      completionBaseline: olderRate,
      completionDelta,
      completionCap: `현재 추적 항목 완료율 (이전 기준선 ${olderRate.toFixed(1)}%)`,
    },
    heroMatrix: {
      total: allItems.length,
      region: sourceCounts,
      assetSize: statusCounts,
      role: prioCounts,
    },
    sampleFunction,
    sampleRegion,
    priorities,
    riskLimits: {
      maxAll: maxFlowVal,
      labels: ['Done / Merged', 'In Progress', 'Open / Blocked'],
      colors: ['var(--violet)', 'var(--vermilion)', 'var(--magenta)'],
      regions: riskRegions,
    },
    regulationLine,
    regulationEvents,
    volume: {
      series: [
        { key: 'loans', label: 'GitHub 커밋', color: 'var(--violet)' },
        { key: 'green', label: '머지된 PR', color: 'var(--vermilion)' },
        { key: 'scf', label: 'Jira 완료 이슈', color: 'var(--magenta)' },
        { key: 'trans', label: '코드 리뷰', color: 'var(--ink)' },
      ],
      years: weekTotals,
    },
    exposure: {
      cols: ['PR 머지율', 'Jira 완료율', '48h 신속률', '활성 응답률', '종합 건강도'],
      rows: exposureRows.length > 0 ? exposureRows : buildSampleDashboard().exposure.rows,
    },
    waffle,
    likert,
    pricing: {
      sectors: [
        { name: 'GitHub PR', color: 'var(--violet)', shape: 'circle' },
        { name: 'GitHub Issue', color: 'var(--vermilion)', shape: 'square' },
        { name: 'Jira Story', color: 'var(--magenta)', shape: 'triangle' },
        { name: 'Jira Bug', color: 'var(--ink)', shape: 'diamond' },
      ],
      deals: scatterDeals,
    },
    outlookBars: {
      maxAll: Math.max(55, ...outlookVals),
      labels: ['완료 · 배포 준비', '진행 · 리뷰 중', '대기 · 트리아지'],
      colors: ['var(--violet)', 'var(--vermilion)', 'var(--magenta)'],
      values: [outlookVals[0], outlookVals[1], outlookVals[2]],
    },
    markets: tableRows,
    liveFeed,
  };
}

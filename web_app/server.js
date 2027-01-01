'use strict';

const http = require('node:http');
const https = require('node:https');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const PORT = Number(process.env.PORT || 3080);
const HOST = process.env.HOST || '';

const ROOT_DIR = __dirname;
const PUBLIC_DIR = path.join(ROOT_DIR, 'public');
const WEBSDK_DIR = path.resolve(ROOT_DIR, '..', 'assets', 'websdk', 'dist');
const DATA_DIR = path.join(ROOT_DIR, 'data');
const SETTINGS_FILE = path.join(DATA_DIR, 'settings.json');

fs.mkdirSync(DATA_DIR, { recursive: true });

// ---------------------------------------------------------------------------
// Settings persistence
// ---------------------------------------------------------------------------
const defaultSettings = {
  mode: 'hikPartnerPro', // hikPartnerPro | hikConnectTeams | deviceGateway
  hppAppKey: '',
  hppSecretKey: '',
  hppSafeKey: '',
  hctRegionUrl: 'https://isgp-team.hikcentralconnect.com',
  hctAppKey: '',
  hctSecretKey: '',
  hctStreamCode: '',
  gatewayUrl: 'http://127.0.0.1:80',
  wsUrl: 'ws://127.0.0.1:7681',
  username: 'admin',
  password: '',
  streamType: 'sub', // sub | main
  notificationsEnabled: false, // Default OFF
  deviceAliases: {},
};

// MS Dashboard Supabase (ho_auth + cctv_users)
const MS_SUPABASE_URL = 'https://zellqsyvjfgnlwredhtt.supabase.co';
const MS_SUPABASE_KEY = 'sb_publishable_-AUTIjFF1f7h2X71pwgqGw_C7fXkQO3';

async function sbRequest(pathAndQuery, options = {}) {
  const res = await fetch(`${MS_SUPABASE_URL}/rest/v1/${pathAndQuery}`, {
    ...options,
    headers: {
      apikey: MS_SUPABASE_KEY,
      Authorization: `Bearer ${MS_SUPABASE_KEY}`,
      'Content-Type': 'application/json',
      Prefer: 'return=representation',
      ...(options.headers || {}),
    },
  });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch {}
  if (!res.ok) throw new Error(json?.message || `Supabase HTTP ${res.status}: ${text.slice(0, 200)}`);
  return json;
}

async function msLogin(username, password) {
  const u = String(username || '').trim();
  const pw = String(password || '').trim();
  if (!u || !pw) throw new Error('Username and password are required');

  const cctvRows = await sbRequest(`cctv_users?username=eq.${encodeURIComponent(u)}&limit=1`);
  if (Array.isArray(cctvRows) && cctvRows.length > 0) {
    const row = cctvRows[0];
    if (row.is_active === false) throw new Error('This CCTV account is disabled');
    if (String(row.password || '') !== pw) throw new Error('Incorrect password');
    return {
      id: row.id,
      username: row.username,
      full_name: row.full_name || row.username,
      role: row.role || 'viewer',
      allowed_devices: Array.isArray(row.allowed_devices) ? row.allowed_devices : [],
      can_playback: row.can_playback !== false,
      is_active: row.is_active !== false,
      is_ho_admin: false,
    };
  }

  const hoRows = await sbRequest(`ho_auth?username=eq.${encodeURIComponent(u)}&limit=1`);
  if (Array.isArray(hoRows) && hoRows.length > 0) {
    const row = hoRows[0];
    if (String(row.password || '') !== pw) throw new Error('Incorrect password');
    return {
      id: row.id,
      username: row.username,
      full_name: `${row.name || row.username} (MS Dashboard Admin)`,
      role: 'admin',
      allowed_devices: [],
      can_playback: true,
      is_active: true,
      is_ho_admin: true,
    };
  }
  throw new Error('Username not found in MS Dashboard or CCTV Users');
}

function loadSettings() {
  try {
    if (fs.existsSync(SETTINGS_FILE)) {
      return { ...defaultSettings, ...JSON.parse(fs.readFileSync(SETTINGS_FILE, 'utf8')) };
    }
  } catch {}
  return { ...defaultSettings };
}

function saveSettings(next) {
  settings = { ...settings, ...next };
  fs.writeFileSync(SETTINGS_FILE, JSON.stringify(settings, null, 2), 'utf8');
  hppToken = null;
  hctToken = null;
  restartAlertWorker();
}

let settings = loadSettings();

// ---------------------------------------------------------------------------
// Token caches & HTTP helpers
// ---------------------------------------------------------------------------
let hppToken = null; // { accessToken, areaDomain, expiresAt }
let hctToken = null; // { accessToken, areaDomain, expiresAt }

const cleanBase = (u) => String(u || '').trim().replace(/\/+$/, '');

async function fetchJson(url, options = {}, timeoutMs = 15000) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), timeoutMs);
  try {
    const res = await fetch(url, { ...options, signal: ctrl.signal });
    const text = await res.text();
    let json = {};
    try {
      json = text ? JSON.parse(text) : {};
    } catch {
      throw new Error(`HTTP ${res.status}: ${text.slice(0, 300)}`);
    }
    if (!res.ok) {
      throw new Error(`HTTP ${res.status}: ${json.message || text.slice(0, 300)}`);
    }
    return json;
  } finally {
    clearTimeout(timer);
  }
}

// ---------------------------------------------------------------------------
// Hik-Partner Pro OpenAPI V2.15.500
// ---------------------------------------------------------------------------
async function ensureHppToken() {
  if (hppToken && Date.now() < hppToken.expiresAt - 5 * 60 * 1000) return hppToken;
  if (!settings.hppAppKey || !settings.hppSecretKey) {
    throw new Error('Hik-Partner Pro API Key and API Secret are required in Settings');
  }
  const body = await fetchJson('https://api.hik-partner.com/api/hpcgw/v1/token/get', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ appKey: settings.hppAppKey, secretKey: settings.hppSecretKey }),
  });
  if (String(body.errorCode ?? '0') !== '0') {
    throw new Error(`HPP Token Error ${body.errorCode}: ${body.message || ''}`);
  }
  const data = body.data && typeof body.data === 'object' ? body.data : body;
  const exp = Number(data.expireTime || 0);
  const expMs = exp > 9999999999 ? exp : exp * 1000;
  hppToken = {
    accessToken: String(data.accessToken || '').trim(),
    areaDomain: cleanBase(data.areaDomain || 'https://isgpapi.hik-partner.com'),
    expiresAt: expMs > 0 ? expMs : Date.now() + 6 * 24 * 3600 * 1000,
  };
  return hppToken;
}

async function hppPost(apiPath, payload = {}, timeoutMs = 15000) {
  const tok = await ensureHppToken();
  const body = await fetchJson(
    `${tok.areaDomain}${apiPath}`,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${tok.accessToken}`,
      },
      body: JSON.stringify(payload),
    },
    timeoutMs
  );
  const code = String(body.errorCode ?? '0');
  if (code !== '0') {
    if (code === 'LAP500004' || code.includes('TOKEN')) hppToken = null;
    throw new Error(`HPP Error ${code}: ${body.message || JSON.stringify(body)}`);
  }
  return body;
}

// ---------------------------------------------------------------------------
// Hik-Connect for Teams (HCT) OpenAPI V2.15
// ---------------------------------------------------------------------------
async function ensureHctToken() {
  if (hctToken && Date.now() < hctToken.expiresAt - 5 * 60 * 1000) return hctToken;
  if (!settings.hctAppKey || !settings.hctSecretKey) {
    throw new Error('Hik-Connect for Teams AppKey and SecretKey are required in Settings');
  }
  const base = cleanBase(settings.hctRegionUrl);
  const body = await fetchJson(`${base}/api/hccgw/platform/v1/token/get`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ appKey: settings.hctAppKey, secretKey: settings.hctSecretKey }),
  });
  if (String(body.errorCode ?? '0') !== '0') {
    throw new Error(`HCT Token Error ${body.errorCode}: ${body.message || ''}`);
  }
  const data = body.data || {};
  const exp = Number(data.expireTime || 0);
  const expMs = exp > 9999999999 ? exp : exp * 1000;
  hctToken = {
    accessToken: String(data.accessToken || '').trim(),
    areaDomain: cleanBase(data.areaDomain || base),
    expiresAt: expMs > 0 ? expMs : Date.now() + 6 * 24 * 3600 * 1000,
  };
  return hctToken;
}

async function hctPost(apiPath, payload = {}, timeoutMs = 15000) {
  const tok = await ensureHctToken();
  const body = await fetchJson(
    `${tok.areaDomain}${apiPath}`,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Token: tok.accessToken,
      },
      body: JSON.stringify(payload),
    },
    timeoutMs
  );
  const code = String(body.errorCode ?? '0');
  if (code !== '0') {
    if (code.includes('TOKEN') || code === 'OPENAPI000007' || code === 'LAP500004') {
      hctToken = null;
    }
    throw new Error(`HCT Error ${code}: ${body.message || JSON.stringify(body)}`);
  }
  return body;
}

// ---------------------------------------------------------------------------
// Hik DeviceGateway V1.8.2 (RFC 2617 HTTP Digest Auth)
// ---------------------------------------------------------------------------
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex');

function parseDigestHeader(header) {
  const out = {};
  const re = /(\w+)=(?:"([^"]+)"|([^,\s]+))/g;
  let m;
  while ((m = re.exec(header || ''))) {
    out[m[1]] = m[2] ?? m[3] ?? '';
  }
  return out;
}

function buildDigestAuth(method, uriPath, challenge, user, pass) {
  const p = parseDigestHeader(challenge);
  const realm = p.realm || '';
  const nonce = p.nonce || '';
  const qop = (p.qop || '').split(',')[0].trim();
  const opaque = p.opaque || '';
  const nc = '00000001';
  const cnonce = crypto.randomBytes(8).toString('hex');
  const ha1 = md5(`${user}:${realm}:${pass}`);
  const ha2 = md5(`${method}:${uriPath}`);
  const resp = qop
    ? md5(`${ha1}:${nonce}:${nc}:${cnonce}:${qop}:${ha2}`)
    : md5(`${ha1}:${nonce}:${ha2}`);
  let auth = `Digest username="${user}", realm="${realm}", nonce="${nonce}", uri="${uriPath}", response="${resp}"`;
  if (qop) auth += `, qop=${qop}, nc=${nc}, cnonce="${cnonce}"`;
  if (opaque) auth += `, opaque="${opaque}"`;
  return auth;
}

async function gatewayRequest(method, apiPath, payload = null) {
  const base = cleanBase(settings.gatewayUrl);
  const url = new URL(`${base}${apiPath}`);
  const uriPath = `${url.pathname}${url.search}`;
  const bodyStr = payload != null ? JSON.stringify(payload) : undefined;

  let res = await fetch(url, {
    method,
    headers: bodyStr ? { 'Content-Type': 'application/json' } : {},
    body: bodyStr,
  });
  if (res.status === 401) {
    const www = res.headers.get('www-authenticate') || '';
    const auth = buildDigestAuth(method, uriPath, www, settings.username, settings.password);
    res = await fetch(url, {
      method,
      headers: {
        ...(bodyStr ? { 'Content-Type': 'application/json' } : {}),
        Authorization: auth,
      },
      body: bodyStr,
    });
  }
  const text = await res.text();
  if (!res.ok) throw new Error(`Gateway HTTP ${res.status}: ${text.slice(0, 300)}`);
  return text ? JSON.parse(text) : {};
}

function normalizeRtspUrl(raw) {
  const u = String(raw || '').replace(/&amp;/g, '&').trim();
  if (u.startsWith('rtsp://')) return u;
  const gw = new URL(cleanBase(settings.gatewayUrl));
  return `rtsp://${gw.hostname}:554${u.startsWith('/') ? u : '/' + u}`;
}

// ---------------------------------------------------------------------------
// Unified Backend Operations
// ---------------------------------------------------------------------------
async function fetchInventory() {
  if (settings.mode === 'hikPartnerPro') {
    const [sitesRes, devsRes] = await Promise.all([
      hppPost('/api/hpcgw/v1/site/search', { search: '', page: 0, pageSize: 100 }).catch(() => ({ data: {} })),
      hppPost('/api/hpcgw/v1/device/list', { page: 1, pageSize: 100 }),
    ]);
    const siteRows = sitesRes.data?.rows || sitesRes.data?.list || [];
    const areas = siteRows.map((e) => ({
      id: String(e.id ?? e.siteId ?? ''),
      name: String(e.siteName ?? e.name ?? e.id ?? ''),
    })).filter((a) => a.id);

    const devRows = devsRes.data?.rows || [];
    const aliases = settings.deviceAliases || {};
    const devices = devRows.map((d) => {
      const serial = String(d.deviceSerial ?? '').trim();
      const id = String(d.id ?? '');
      return {
        id,
        name: aliases[serial] || aliases[id] || String(d.deviceName ?? serial),
        serialNo: serial,
        category: String(d.deviceCategory ?? '1'),
        model: String(d.deviceType ?? ''),
        online: String(d.deviceOnlineStatus ?? 0) === '1',
        addTime: String(d.deviceAddTime ?? ''),
      };
    });

    const cameras = [];
    for (const d of devices) {
      if (!d.serialNo) continue;
      try {
        const camRes = await hppPost('/api/hpcgw/v1/device/camera/list', { deviceSerial: d.serialNo });
        const list = Array.isArray(camRes.data) ? camRes.data : [];
        for (const c of list) {
          const ch = Number(c.channelNo || 1);
          cameras.push({
            id: `${d.serialNo}-${ch}`,
            resourceId: '',
            devIndex: d.id,
            deviceSerial: d.serialNo,
            name: String(c.channelName || `${d.name} Ch ${ch}`),
            model: d.model || d.serialNo,
            protocolType: 'hpp',
            channel: ch,
            online: String(c.status ?? 1) === '1',
          });
        }
      } catch {}
    }
    return { areas, devices, cameras };
  }

  if (settings.mode === 'hikConnectTeams') {
    const [areasRes, devsRes, camsRes] = await Promise.all([
      hctPost('/api/hccgw/resource/v1/areas/get', {
        pageIndex: 1,
        pageSize: 200,
        filter: { parentAreaID: '-1', includeSubArea: 1 },
      }).catch(() => ({ data: {} })),
      hctPost('/api/hccgw/resource/v1/devices/get', {
        pageIndex: 1,
        pageSize: 200,
        deviceCategory: 'encodingDevice',
      }),
      hctPost('/api/hccgw/resource/v1/areas/cameras/get', {
        pageIndex: 1,
        pageSize: 200,
        filter: { areaID: '-1', includeSubArea: 1 },
      }),
    ]);

    const areas = (areasRes.data?.area || []).map((a) => ({
      id: String(a.id || ''),
      name: String(a.name || ''),
    })).filter((a) => a.id);

    const devices = (devsRes.data?.device || []).map((d) => ({
      id: String(d.id || ''),
      name: String(d.name || d.serialNo || ''),
      serialNo: String(d.serialNo || '').trim(),
      category: String(d.category || 'encodingDevice'),
      model: String(d.type || ''),
      online: String(d.onlineStatus ?? 0) === '1',
      addTime: String(d.addTime || ''),
    }));

    const cameras = (camsRes.data?.camera || []).map((c) => {
      const devInfo = c.device?.devInfo || {};
      const chInfo = c.device?.channelInfo || {};
      const serial = String(devInfo.serialNo || c.deviceSerial || '');
      const ch = Number(chInfo.no || c.channelNo || 1);
      const resId = String(c.id || '');
      return {
        id: resId || `${serial}-${ch}`,
        resourceId: resId,
        devIndex: String(devInfo.id || ''),
        deviceSerial: serial,
        name: String(c.name || `${serial} Ch ${ch}`),
        model: serial,
        protocolType: 'hct',
        channel: ch,
        online: String(c.online ?? '1') === '1',
      };
    });
    return { areas, devices, cameras };
  }

  // Hik DeviceGateway V1.8.2
  const res = await gatewayRequest('POST', '/ISAPI/ContentMgmt/DeviceMgmt/deviceList?format=json', {
    SearchDescription: {
      position: 0,
      maxResult: 100,
      Filter: {
        key: '',
        devType: 'encodingDev',
        protocolType: ['ehome', 'ehomeV5'],
        devStatus: ['online', 'offline', 'sleep'],
      },
    },
  });
  const matches = res.SearchResult?.MatchList || [];
  const devices = [];
  const cameras = [];
  for (const item of matches) {
    const dev = item.Device;
    if (!dev) continue;
    const devIndex = String(dev.devIndex || '');
    const devName = String(dev.devName || devIndex);
    const devMode = String(dev.devMode || '');
    const online = String(dev.devStatus || 'online') === 'online';
    const chCount = Math.max(1, Number(dev.videoChannelNum || 1));
    devices.push({ id: devIndex, name: devName, serialNo: devIndex, model: devMode, online, category: 'encodingDev' });
    for (let ch = 1; ch <= chCount; ch++) {
      cameras.push({
        id: `${devIndex}-${ch}`,
        resourceId: '',
        devIndex,
        deviceSerial: devIndex,
        name: chCount === 1 ? devName : `${devName} - Ch ${ch}`,
        model: devMode,
        protocolType: String(dev.protocolType || 'ehomeV5'),
        channel: ch,
        online,
      });
    }
  }
  return { areas: [], devices, cameras };
}

async function addDevice(body) {
  const { name = '', serialNo = '', verifyCode = '', areaId = '' } = body;
  if (!serialNo || !verifyCode) throw new Error('Serial No. and Verification Code are required');

  if (settings.mode === 'hikPartnerPro') {
    if (!areaId) throw new Error('Please select a Site first');
    const res = await hppPost('/api/hpcgw/v2/device/add', {
      deviceList: [{ deviceSerial: serialNo, validateCode: verifyCode }],
      siteId: areaId,
    });
    const okList = res.data?.addSuccessList || [];
    const failList = res.data?.addFailedList || [];
    if (okList.length > 0) return { ok: true, message: `Device ${serialNo} added to site successfully` };
    const reason = failList[0]?.failReason || 'unknown error';
    return { ok: false, message: `Add failed: ${reason}` };
  }

  if (settings.mode === 'hikConnectTeams') {
    const res = await hctPost('/api/hccgw/resource/v1/devices/add', {
      deviceCategory: 'encodingDevice',
      deviceInfo: {
        name: name || serialNo,
        ezvizSerialNo: serialNo,
        ezvizVerifyCode: verifyCode,
        userName: '',
        password: '',
        streamSecretKey: verifyCode,
      },
      importToArea: { areaID: areaId, enable: areaId ? '1' : '0' },
      timeZone: { id: '26', applyToDevice: '0' },
    });
    const r = res.data?.addDeviceResponse || {};
    if (Number(r.succeeded || 0) > 0) return { ok: true, message: `Added ${serialNo} successfully` };
    return { ok: false, message: `Add failed (${r.deviceList?.[0]?.errorCode || 'unknown'})` };
  }

  throw new Error('Device Serial Add is supported in Hik-Partner Pro and Hik-Connect for Teams modes');
}

async function editDevice({ deviceId, serialNo = '', newName = '' }) {
  const trimmed = String(newName || '').trim();
  if (!trimmed) throw new Error('Device name is required');
  if (settings.mode === 'hikPartnerPro') {
    try {
      await hppPost('/api/hpcgw/v1/device/update', {
        id: deviceId,
        deviceSerial: serialNo,
        deviceName: trimmed,
      });
    } catch {}
  } else if (settings.mode === 'hikConnectTeams') {
    try {
      await hctPost('/api/hccgw/resource/v1/devices/update', {
        deviceInfo: { id: deviceId, name: trimmed },
      });
    } catch {}
  }
  const key = serialNo || deviceId;
  if (key) {
    settings.deviceAliases = { ...(settings.deviceAliases || {}), [key]: trimmed };
    fs.writeFileSync(SETTINGS_FILE, JSON.stringify(settings, null, 2), 'utf8');
  }
  return { ok: true, message: 'Device updated' };
}

const pad2 = (n) => String(n).padStart(2, '0');
const fmtSpace = (d) =>
  `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())} ${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}`;
const fmtIsoLocal = (d) =>
  `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}T${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}`;

async function getLiveStream(cam) {
  if (settings.mode === 'hikPartnerPro') {
    throw new Error(
      'Hik-Partner Pro OpenAPI does not expose a browser video stream URL (only Windows/Android HPNetSDK). ' +
        'Use Hik-Connect for Teams (HLS) or Hik DeviceGateway (WebSDK WASM) for Live View in Web Browser.'
    );
  }
  if (settings.mode === 'hikConnectTeams') {
    const res = await hctPost('/api/hccgw/video/v1/live/address/get', {
      deviceSerial: cam.deviceSerial,
      resourceId: cam.resourceId,
      type: '1',
      protocol: 2, // HLS (.m3u8)
      quality: settings.streamType === 'main' ? '1' : '2',
      expireTime: 3600,
      ...(settings.hctStreamCode ? { code: settings.hctStreamCode } : {}),
    });
    const url = res.data?.url || res.data?.playUrl || '';
    if (!url) throw new Error('Empty HLS playUrl returned (check if stream encryption is enabled on device)');
    return { engine: 'hls', url };
  }
  const res = await gatewayRequest(
    'POST',
    `/ISAPI/System/streamMedia?format=json&devIndex=${encodeURIComponent(cam.devIndex)}`,
    {
      StreamInfo: {
        id: String(cam.channel || 1),
        streamType: settings.streamType,
        method: 'preview',
      },
    }
  );
  const url = res.MediaAccessInfo?.URL || '';
  if (!url) throw new Error('Empty MediaAccessInfo.URL from DeviceGateway');
  return {
    engine: 'jsplugin',
    accessUrl: settings.wsUrl,
    rtspUrl: normalizeRtspUrl(url),
    auth: `${settings.username}:${settings.password}`,
  };
}

async function searchRecordings({ camera, startIso, endIso, targetType = 0 }) {
  const start = new Date(startIso);
  const end = new Date(endIso);
  if (settings.mode === 'hikPartnerPro') {
    throw new Error('Hik-Partner Pro OpenAPI has no REST recording search API. Switch to Hik-Connect for Teams or DeviceGateway.');
  }
  if (settings.mode === 'hikConnectTeams') {
    const res = await hctPost('/api/hccgw/video/v1/record/element/search', {
      pageSize: 50,
      pageIndex: 1,
      cameraId: camera.resourceId,
      filter: {
        timeType: 1,
        beginTime: start.toISOString(),
        endTime: end.toISOString(),
        targetType,
      },
    });
    return (res.data?.recordList || []).map((r) => ({
      startTime: r.beginTime || r.startTime,
      endTime: r.endTime,
      playbackUri: '',
      trackId: camera.channel,
      codecType: String(r.targetType ?? targetType) === '1' ? 'Cloud' : 'Local SD/NVR',
      targetType: Number(r.targetType ?? targetType),
    }));
  }
  const trackId = Number(camera.channel || 1) * 100 + 1;
  const res = await gatewayRequest(
    'POST',
    `/ISAPI/ContentMgmt/search?format=json&devIndex=${encodeURIComponent(camera.devIndex)}`,
    {
      CMSearchDescription: {
        searchID: `SEARCH-${Date.now()}`,
        trackIDList: [{ trackID: trackId }],
        timeSpanList: [{ timeSpan: { startTime: start.toISOString(), endTime: end.toISOString() } }],
        contentTypeList: [{ contentType: 'video' }],
        maxResults: 40,
        searchResultPostion: 0,
        metadataList: [{ metadataDescriptor: 'recordType.meta.hikvision.com' }],
      },
    }
  );
  const matches = res.CMSearchResult?.matchList || [];
  return matches
    .map((m) => m.searchMatchItem)
    .filter(Boolean)
    .map((item) => ({
      startTime: item.timeSpan?.startTime,
      endTime: item.timeSpan?.endTime,
      playbackUri: normalizeRtspUrl(item.mediaSegmentDescriptor?.playbackURI || ''),
      trackId: Number(item.trackID || trackId),
      codecType: String(item.mediaSegmentDescriptor?.codecType || ''),
      targetType: 0,
    }))
    .filter((s) => s.playbackUri);
}

async function getPlaybackStream({ camera, startIso, endIso, targetType = 0, playbackUri = '' }) {
  const start = new Date(startIso);
  const end = new Date(endIso);
  if (settings.mode === 'hikPartnerPro') {
    throw new Error('Hik-Partner Pro OpenAPI has no browser playback URL. Switch to Hik-Connect for Teams or DeviceGateway.');
  }
  if (settings.mode === 'hikConnectTeams') {
    const res = await hctPost('/api/hccgw/video/v1/live/address/get', {
      deviceSerial: camera.deviceSerial,
      resourceId: camera.resourceId,
      type: targetType === 1 ? '3' : '2',
      protocol: 2,
      quality: settings.streamType === 'main' ? '1' : '2',
      expireTime: 3600,
      startTime: fmtSpace(start),
      stopTime: fmtSpace(end),
      ...(settings.hctStreamCode ? { code: settings.hctStreamCode } : {}),
    });
    const url = res.data?.url || res.data?.playUrl || '';
    if (!url) throw new Error('Empty HLS playback URL');
    return { engine: 'hls', url };
  }
  if (playbackUri) {
    return {
      engine: 'jsplugin',
      accessUrl: settings.wsUrl,
      rtspUrl: playbackUri,
      auth: `${settings.username}:${settings.password}`,
    };
  }
  const res = await gatewayRequest(
    'POST',
    `/ISAPI/System/streamMedia?format=json&devIndex=${encodeURIComponent(camera.devIndex)}`,
    {
      StreamInfo: {
        id: String(camera.channel || 1),
        streamType: settings.streamType,
        method: 'playback',
        PlayBackParams: { startTime: fmtIsoLocal(start), endTime: fmtIsoLocal(end) },
      },
    }
  );
  const url = res.MediaAccessInfo?.URL || '';
  if (!url) throw new Error('Empty playback URL');
  return {
    engine: 'jsplugin',
    accessUrl: settings.wsUrl,
    rtspUrl: normalizeRtspUrl(url),
    auth: `${settings.username}:${settings.password}`,
  };
}

// ---------------------------------------------------------------------------
// Real-Time Alerts Worker + SSE Broadcast
// ---------------------------------------------------------------------------
const alertState = {
  connected: false,
  lastHeartbeat: null,
  lastError: null,
  events: [],
};
const seenAlerts = new Set();
const sseClients = new Set();
let alertTimer = null;
let pollingAlert = false;

function broadcast(eventName, data) {
  const payload = `event: ${eventName}\ndata: ${JSON.stringify(data)}\n\n`;
  for (const res of sseClients) {
    try {
      res.write(payload);
    } catch {
      sseClients.delete(res);
    }
  }
}

function pushAlert(raw) {
  const id = String(raw.id || `${raw.deviceSerial || ''}-${raw.type || ''}-${Date.now()}`);
  if (seenAlerts.has(id)) return;
  seenAlerts.add(id);
  const ev = {
    id,
    deviceSerial: String(raw.deviceSerial || ''),
    devIndex: String(raw.devIndex || ''),
    channelId: Number(raw.channelId || 1),
    cameraName: String(raw.cameraName || raw.deviceSerial || 'Camera'),
    type: String(raw.type || 'Alarm'),
    time: raw.time || new Date().toISOString(),
    description: String(raw.description || ''),
    read: false,
  };
  alertState.events.unshift(ev);
  if (alertState.events.length > 500) alertState.events.length = 500;
  broadcast('alert', ev);
}

function stopAlertWorker() {
  if (alertTimer) clearInterval(alertTimer);
  alertTimer = null;
  alertState.connected = false;
  broadcast('status', {
    connected: alertState.connected,
    lastHeartbeat: alertState.lastHeartbeat,
    lastError: alertState.lastError,
  });
}

async function restartAlertWorker() {
  stopAlertWorker();
  alertState.lastError = null;
  if (!settings.notificationsEnabled) {
    broadcast('status', { connected: false, lastHeartbeat: null, lastError: null });
    return;
  }
  if (settings.mode === 'hikPartnerPro') {
    if (!settings.hppAppKey || !settings.hppSecretKey) return;
    try {
      await hppPost('/api/hpcgw/v1/mq/subscribe', { subType: 1, subMode: 'all' });
      alertState.connected = true;
      alertState.lastHeartbeat = new Date().toISOString();
      broadcast('status', { connected: true, lastHeartbeat: alertState.lastHeartbeat, lastError: null });
      alertTimer = setInterval(pollHppAlerts, 3000);
      pollHppAlerts();
    } catch (e) {
      alertState.lastError = e.message;
      broadcast('status', { connected: false, lastHeartbeat: alertState.lastHeartbeat, lastError: e.message });
    }
  } else if (settings.mode === 'hikConnectTeams') {
    if (!settings.hctAppKey || !settings.hctSecretKey) return;
    try {
      await hctPost('/api/hccgw/alarm/v1/mq/subscribe', { subscribeType: 1, subscribeMode: 0 });
      alertState.connected = true;
      alertState.lastHeartbeat = new Date().toISOString();
      broadcast('status', { connected: true, lastHeartbeat: alertState.lastHeartbeat, lastError: null });
      alertTimer = setInterval(pollHctAlerts, 3000);
      pollHctAlerts();
    } catch (e) {
      alertState.lastError = e.message;
      broadcast('status', { connected: false, lastHeartbeat: alertState.lastHeartbeat, lastError: e.message });
    }
  }
}

function extractXmlTag(xml, tag) {
  const m = new RegExp(`<${tag}[^>]*>([^<]*)</${tag}>`, 'i').exec(xml || '');
  return m ? m[1].trim() : '';
}

async function pollHppAlerts() {
  if (pollingAlert || settings.mode !== 'hikPartnerPro') return;
  pollingAlert = true;
  try {
    const body = await hppPost('/api/hpcgw/v1/mq/messages', {}, 25000);
    alertState.lastHeartbeat = new Date().toISOString();
    alertState.lastError = null;
    alertState.connected = true;
    const list = body.data?.list || [];
    for (const raw of list) {
      const serial = String(raw.deviceSerial || '');
      let parsed = {};
      if (typeof raw.alarmData === 'string') {
        const s = raw.alarmData.trim();
        if (s.startsWith('<')) {
          parsed = {
            deviceSerial: extractXmlTag(s, 'deviceSerial') || serial,
            channelID: Number(extractXmlTag(s, 'channelID') || extractXmlTag(s, 'dynChannelID') || 1),
            channelName: extractXmlTag(s, 'channelName'),
            eventType: extractXmlTag(s, 'eventType'),
            dateTime: extractXmlTag(s, 'dateTime'),
            eventDescription: extractXmlTag(s, 'eventDescription'),
          };
        } else {
          try { parsed = JSON.parse(s); } catch {}
        }
      } else if (raw.alarmData && typeof raw.alarmData === 'object') {
        parsed = raw.alarmData;
      }
      pushAlert({
        id: parsed.id || `${serial}-${parsed.eventType || ''}-${parsed.dateTime || Date.now()}-${Math.random()}`,
        deviceSerial: parsed.deviceSerial || serial,
        channelId: parsed.channelID || parsed.channelNo || 1,
        cameraName: parsed.channelName || parsed.deviceSerial || serial || 'Hik-Partner Pro',
        type: parsed.eventType || parsed.alarmType || `Alarm (${raw.formatType || 'HPP'})`,
        time: parsed.dateTime || new Date().toISOString(),
        description: parsed.eventDescription || '',
      });
    }
    if (body.data?.batchId) {
      hppPost('/api/hpcgw/v1/mq/offset', { batchId: body.data.batchId }).catch(() => {});
    }
    broadcast('status', { connected: true, lastHeartbeat: alertState.lastHeartbeat, lastError: null });
  } catch (e) {
    alertState.lastError = e.message;
    broadcast('status', { connected: alertState.connected, lastHeartbeat: alertState.lastHeartbeat, lastError: e.message });
  } finally {
    pollingAlert = false;
  }
}

async function pollHctAlerts() {
  if (pollingAlert || settings.mode !== 'hikConnectTeams') return;
  pollingAlert = true;
  try {
    const body = await hctPost('/api/hccgw/alarm/v1/mq/messages', { maxNumberPerTime: 100 }, 25000);
    alertState.lastHeartbeat = new Date().toISOString();
    alertState.lastError = null;
    alertState.connected = true;
    const list = body.data?.messages || body.data?.list || [];
    for (const item of list) {
      pushAlert({
        id: item.msgId || item.id,
        deviceSerial: item.deviceSerial || '',
        channelId: item.channelNo || item.channelID || 1,
        cameraName: item.cameraName || item.deviceName || item.deviceSerial || 'Camera',
        type: item.eventType || item.alarmType || 'Alarm',
        time: item.occurTime || item.dateTime || new Date().toISOString(),
        description: item.eventDescription || item.alarmName || '',
      });
    }
    if (body.data?.batchId) {
      hctPost('/api/hccgw/alarm/v1/mq/messages/complete', { batchId: body.data.batchId }).catch(() => {});
    }
    broadcast('status', { connected: true, lastHeartbeat: alertState.lastHeartbeat, lastError: null });
  } catch (e) {
    alertState.lastError = e.message;
    broadcast('status', { connected: alertState.connected, lastHeartbeat: alertState.lastHeartbeat, lastError: e.message });
  } finally {
    pollingAlert = false;
  }
}

// ---------------------------------------------------------------------------
// Static file & HTTP router
// ---------------------------------------------------------------------------
const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.wasm': 'application/wasm',
  '.mem': 'application/octet-stream',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.ico': 'image/x-icon',
};

function sendJson(res, status, data) {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-cache' });
  res.end(JSON.stringify(data));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8');
      if (!raw) return resolve({});
      try {
        resolve(JSON.parse(raw));
      } catch (e) {
        reject(new Error('Invalid JSON body'));
      }
    });
    req.on('error', reject);
  });
}

function serveFile(res, baseDir, relPath) {
  const safePath = path.normalize(relPath).replace(/^(\.\.[/\\])+/, '');
  const full = path.join(baseDir, safePath);
  if (!full.startsWith(baseDir) || !fs.existsSync(full) || fs.statSync(full).isDirectory()) {
    res.writeHead(404);
    res.end('Not found');
    return;
  }
  const ext = path.extname(full).toLowerCase();
  res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream' });
  fs.createReadStream(full).pipe(res);
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://${req.headers.host}`);
  const p = url.pathname;

  try {
    // API routes
    if (p === '/api/settings' && req.method === 'GET') {
      return sendJson(res, 200, settings);
    }
    if (p === '/api/settings' && req.method === 'POST') {
      const body = await readBody(req);
      saveSettings(body);
      return sendJson(res, 200, { ok: true, settings });
    }
    if (p === '/api/inventory' && req.method === 'GET') {
      const data = await fetchInventory();
      return sendJson(res, 200, data);
    }
    if (p === '/api/auth/login' && req.method === 'POST') {
      const body = await readBody(req);
      const user = await msLogin(body.username, body.password);
      return sendJson(res, 200, { ok: true, user });
    }
    if (p === '/api/users' && req.method === 'GET') {
      const users = await sbRequest('cctv_users?order=id.desc');
      return sendJson(res, 200, { users: Array.isArray(users) ? users : [] });
    }
    if (p === '/api/users' && req.method === 'POST') {
      const b = await readBody(req);
      const created = await sbRequest('cctv_users', {
        method: 'POST',
        body: JSON.stringify({
          username: String(b.username || '').trim(),
          password: String(b.password || '').trim(),
          full_name: String(b.full_name || '').trim(),
          role: b.role === 'admin' ? 'admin' : 'viewer',
          allowed_devices: Array.isArray(b.allowed_devices) ? b.allowed_devices : [],
          can_playback: b.can_playback !== false,
          is_active: true,
        }),
      });
      return sendJson(res, 200, { ok: true, user: created?.[0] || null });
    }
    if (p === '/api/users' && req.method === 'PATCH') {
      const b = await readBody(req);
      if (!b.id) throw new Error('User id is required');
      const patch = {
        full_name: String(b.full_name || '').trim(),
        role: b.role === 'admin' ? 'admin' : 'viewer',
        allowed_devices: Array.isArray(b.allowed_devices) ? b.allowed_devices : [],
        can_playback: b.can_playback !== false,
        is_active: b.is_active !== false,
        updated_at: new Date().toISOString(),
      };
      if (b.password && String(b.password).trim()) patch.password = String(b.password).trim();
      const updated = await sbRequest(`cctv_users?id=eq.${encodeURIComponent(b.id)}`, {
        method: 'PATCH',
        body: JSON.stringify(patch),
      });
      return sendJson(res, 200, { ok: true, user: updated?.[0] || null });
    }
    if (p === '/api/devices/add' && req.method === 'POST') {
      const body = await readBody(req);
      return sendJson(res, 200, await addDevice(body));
    }
    if (p === '/api/devices/edit' && req.method === 'POST') {
      const body = await readBody(req);
      return sendJson(res, 200, await editDevice(body));
    }
    if (p === '/api/devices/delete' && req.method === 'POST') {
      return sendJson(res, 403, { error: 'Device deletion is disabled. Only Edit is allowed.' });
    }
    if (p === '/api/stream/live' && req.method === 'POST') {
      const body = await readBody(req);
      return sendJson(res, 200, await getLiveStream(body));
    }
    if (p === '/api/recordings/search' && req.method === 'POST') {
      const body = await readBody(req);
      return sendJson(res, 200, { segments: await searchRecordings(body) });
    }
    if (p === '/api/stream/playback' && req.method === 'POST') {
      const body = await readBody(req);
      return sendJson(res, 200, await getPlaybackStream(body));
    }
    if (p === '/api/alerts' && req.method === 'GET') {
      return sendJson(res, 200, alertState);
    }
    if (p === '/api/alerts/mark-read' && req.method === 'POST') {
      for (const e of alertState.events) e.read = true;
      return sendJson(res, 200, { ok: true });
    }
    if (p === '/api/alerts/reconnect' && req.method === 'POST') {
      restartAlertWorker();
      return sendJson(res, 200, { ok: true });
    }
    if (p === '/api/alerts/stream' && req.method === 'GET') {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream',
        'Cache-Control': 'no-cache',
        Connection: 'keep-alive',
      });
      res.write(`event: status\ndata: ${JSON.stringify({
        connected: alertState.connected,
        lastHeartbeat: alertState.lastHeartbeat,
        lastError: alertState.lastError,
      })}\n\n`);
      sseClients.add(res);
      req.on('close', () => sseClients.delete(res));
      return;
    }

    // Serve Hikvision WebSDK WASM assets at /websdk/*
    if (p.startsWith('/websdk/')) {
      return serveFile(res, WEBSDK_DIR, p.slice('/websdk/'.length));
    }

    // Serve SPA static files
    const target = p === '/' ? 'index.html' : p.slice(1);
    return serveFile(res, PUBLIC_DIR, target);
  } catch (err) {
    return sendJson(res, 500, { error: err?.message || String(err) });
  }
});

const onListen = () => {
  console.log(`Hik TPP Web Monitor running at http://localhost:${PORT} and http://127.0.0.1:${PORT}`);
  restartAlertWorker();
};
if (HOST) {
  server.listen(PORT, HOST, onListen);
} else {
  server.listen(PORT, onListen);
}

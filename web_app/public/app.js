(() => {
  'use strict';

  const state = {
    settings: {},
    areas: [],
    devices: [],
    cameras: [],
    alerts: [],
    split: 2,
    selectedSlot: 0,
    audioOn: false,
    pbAudioOn: false,
    hlsLive: new Map(), // slot -> Hls instance
    hlsPb: null,
    jsLive: null,
    jsPb: null,
    collapsedDevices: new Set(),
  };

  const $ = (sel) => document.querySelector(sel);
  const $$ = (sel) => Array.from(document.querySelectorAll(sel));

  async function api(path, opts = {}) {
    const res = await fetch(path, {
      headers: { 'Content-Type': 'application/json' },
      ...opts,
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
    return data;
  }

  function setStatus(id, msg, isError = false) {
    const el = $(id);
    el.textContent = msg;
    el.classList.toggle('error', isError);
  }

  // -------------------------------------------------------------------------
  // Navigation
  // -------------------------------------------------------------------------
  function switchTab(tab) {
    $$('.nav-btn').forEach((b) => b.classList.toggle('active', b.dataset.tab === tab));
    $$('.tab-panel').forEach((p) => p.classList.toggle('active', p.id === `tab-${tab}`));
  }
  $$('.nav-btn').forEach((b) => b.addEventListener('click', () => switchTab(b.dataset.tab)));

  // -------------------------------------------------------------------------
  // Live Grid (HLS + JSPlugin)
  // -------------------------------------------------------------------------
  function renderLiveGrid() {
    const grid = $('#hls-grid');
    grid.className = `video-grid grid-${state.split}`;
    const count = state.split * state.split;
    const existing = grid.children.length;

    if (existing !== count) {
      stopAllHlsLive();
      grid.innerHTML = '';
      for (let i = 0; i < count; i++) {
        const cell = document.createElement('div');
        cell.className = `video-cell${i === state.selectedSlot ? ' selected' : ''}`;
        cell.dataset.slot = String(i);
        cell.innerHTML = `
          <div class="cell-header" id="cell-label-${i}">Window #${i + 1}</div>
          <video id="live-video-${i}" playsinline autoplay muted></video>
        `;
        cell.addEventListener('click', () => selectSlot(i));
        grid.appendChild(cell);
      }
    } else {
      $$('#hls-grid .video-cell').forEach((c, i) => {
        c.classList.toggle('selected', i === state.selectedSlot);
      });
    }
    $('#live-window-chip').textContent = `Window #${state.selectedSlot + 1}`;
  }

  function selectSlot(i) {
    state.selectedSlot = i;
    $$('#hls-grid .video-cell').forEach((c, idx) => c.classList.toggle('selected', idx === i));
    $('#live-window-chip').textContent = `Window #${i + 1}`;
  }

  function stopHlsSlot(slot) {
    const inst = state.hlsLive.get(slot);
    if (inst) {
      inst.destroy();
      state.hlsLive.delete(slot);
    }
    const video = $(`#live-video-${slot}`);
    if (video) {
      video.pause();
      video.removeAttribute('src');
      video.load();
    }
    const lbl = $(`#cell-label-${slot}`);
    if (lbl) lbl.textContent = `Window #${slot + 1}`;
  }

  function stopAllHlsLive() {
    for (const slot of Array.from(state.hlsLive.keys())) stopHlsSlot(slot);
  }

  function attachHls(videoEl, url, onError) {
    if (window.Hls && window.Hls.isSupported()) {
      const hls = new window.Hls({ lowLatencyMode: true, backBufferLength: 30 });
      hls.loadSource(url);
      hls.attachMedia(videoEl);
      hls.on(window.Hls.Events.MANIFEST_PARSED, () => videoEl.play().catch(() => {}));
      hls.on(window.Hls.Events.ERROR, (_, d) => {
        if (d.fatal) onError(`HLS error: ${d.details || d.type}`);
      });
      return hls;
    }
    if (videoEl.canPlayType('application/vnd.apple.mpegurl')) {
      videoEl.src = url;
      videoEl.play().catch(() => {});
      return { destroy: () => {} };
    }
    throw new Error('Browser does not support HLS playback');
  }

  function ensureJsPluginLive() {
    if (state.jsLive) return state.jsLive;
    if (typeof window.JSPlugin !== 'function') {
      throw new Error('Hikvision JSPlugin WebSDK not loaded');
    }
    state.jsLive = new window.JSPlugin({
      szId: 'jsplugin-live',
      szBasePath: '/websdk',
      iCurrentSplit: state.split,
      iMaxSplit: 3,
      oStyle: { borderSelect: '#d32f2f' },
    });
    return state.jsLive;
  }

  function useJsPluginSurface(enable) {
    $('#hls-grid').classList.toggle('hidden', enable);
    $('#jsplugin-live').classList.toggle('hidden', !enable);
  }

  async function playCamera(cam) {
    setStatus('#live-status', `Requesting live stream for ${cam.name}…`);
    try {
      const stream = await api('/api/stream/live', {
        method: 'POST',
        body: JSON.stringify(cam),
      });
      if (stream.engine === 'hls') {
        useJsPluginSurface(false);
        const slot = state.selectedSlot;
        stopHlsSlot(slot);
        const video = $(`#live-video-${slot}`);
        video.muted = !state.audioOn;
        const hls = attachHls(video, stream.url, (err) => setStatus('#live-status', err, true));
        state.hlsLive.set(slot, hls);
        $(`#cell-label-${slot}`).textContent = `${cam.name} (Ch ${cam.channel})`;
      } else if (stream.engine === 'jsplugin') {
        useJsPluginSurface(true);
        const jp = ensureJsPluginLive();
        await jp.JS_Play(stream.accessUrl, {
          playURL: stream.rtspUrl,
          mode: 1,
          auth: stream.auth,
        }, state.selectedSlot);
      }
      setStatus('#live-status', `Window #${state.selectedSlot + 1}: ${cam.name}`);
    } catch (e) {
      setStatus('#live-status', `Failed to start ${cam.name}: ${e.message}`, true);
    }
  }

  // Live toolbar controls
  $$('#split-group button').forEach((btn) => {
    btn.addEventListener('click', () => {
      $$('#split-group button').forEach((b) => b.classList.remove('active'));
      btn.classList.add('active');
      state.split = Number(btn.dataset.split);
      if (state.selectedSlot >= state.split * state.split) state.selectedSlot = 0;
      renderLiveGrid();
      if (state.jsLive) state.jsLive.JS_ArrangeWindow(state.split);
    });
  });

  $('#btn-live-audio').addEventListener('click', () => {
    state.audioOn = !state.audioOn;
    $('#btn-live-audio').textContent = state.audioOn ? '🔊' : '🔇';
    const v = $(`#live-video-${state.selectedSlot}`);
    if (v) v.muted = !state.audioOn;
    if (state.jsLive) {
      if (state.audioOn) state.jsLive.JS_OpenSound(state.selectedSlot);
      else state.jsLive.JS_CloseSound(state.selectedSlot);
    }
  });

  $('#btn-live-snap').addEventListener('click', () => {
    const v = $(`#live-video-${state.selectedSlot}`);
    if (v && v.videoWidth > 0) {
      const c = document.createElement('canvas');
      c.width = v.videoWidth;
      c.height = v.videoHeight;
      c.getContext('2d').drawImage(v, 0, 0);
      const a = document.createElement('a');
      a.href = c.toDataURL('image/jpeg', 0.92);
      a.download = `snapshot_win${state.selectedSlot + 1}_${Date.now()}.jpg`;
      a.click();
      setStatus('#live-status', `Saved snapshot from Window #${state.selectedSlot + 1}`);
    } else if (state.jsLive) {
      state.jsLive.JS_CapturePicture(state.selectedSlot, `snap_${Date.now()}`, 'JPEG');
    }
  });

  $('#btn-live-stop').addEventListener('click', () => {
    stopHlsSlot(state.selectedSlot);
    if (state.jsLive) state.jsLive.JS_Stop(state.selectedSlot);
  });

  $('#btn-live-stop-all').addEventListener('click', () => {
    stopAllHlsLive();
    if (state.jsLive) state.jsLive.JS_StopRealPlayAll();
  });

  $('#btn-live-refresh').addEventListener('click', loadInventory);

  // -------------------------------------------------------------------------
  // Device -> Camera Tree View
  // -------------------------------------------------------------------------
  function renderDeviceTree() {
    const q = $('#tree-search-input').value.trim().toLowerCase();
    const map = new Map();

    for (const d of state.devices) {
      const k = d.serialNo || d.id;
      map.set(k, {
        key: k,
        name: d.name || k,
        subtitle: [d.serialNo, d.model].filter(Boolean).join(' · '),
        online: !!d.online,
        cameras: [],
      });
    }
    for (const c of state.cameras) {
      const k = c.deviceSerial || c.devIndex || c.id;
      if (!map.has(k)) {
        map.set(k, {
          key: k,
          name: c.name.includes(' - Ch ') ? c.name.split(' - Ch ')[0] : c.name,
          subtitle: c.model || k,
          online: !!c.online,
          cameras: [],
        });
      }
      map.get(k).cameras.push(c);
    }

    const container = $('#device-tree');
    container.innerHTML = '';
    let rendered = 0;

    for (const node of map.values()) {
      node.cameras.sort((a, b) => (a.channel || 0) - (b.channel || 0));
      const devMatch = !q || node.name.toLowerCase().includes(q) || node.subtitle.toLowerCase().includes(q);
      const cams = devMatch
        ? node.cameras
        : node.cameras.filter(
            (c) =>
              c.name.toLowerCase().includes(q) ||
              (c.deviceSerial || '').toLowerCase().includes(q) ||
              `ch ${c.channel}`.includes(q)
          );
      if (!devMatch && cams.length === 0) continue;
      rendered++;

      const collapsed = state.collapsedDevices.has(node.key);
      const el = document.createElement('div');
      el.className = 'tree-device';
      el.innerHTML = `
        <div class="tree-device-header">
          <span class="status-dot ${node.online ? 'online' : 'offline'}"></span>
          <div class="tree-dev-info">
            <div class="tree-dev-name"></div>
            <div class="tree-dev-sub"></div>
          </div>
          <span class="tree-chevron">${collapsed ? '▶' : '▼'}</span>
        </div>
        <div class="tree-cameras ${collapsed ? 'hidden' : ''}"></div>
      `;
      el.querySelector('.tree-dev-name').textContent = node.name;
      el.querySelector('.tree-dev-sub').textContent = `${node.subtitle ? node.subtitle + ' · ' : ''}${cams.length} ch`;

      el.querySelector('.tree-device-header').addEventListener('click', () => {
        if (state.collapsedDevices.has(node.key)) state.collapsedDevices.delete(node.key);
        else state.collapsedDevices.add(node.key);
        renderDeviceTree();
      });

      const camList = el.querySelector('.tree-cameras');
      if (cams.length === 0) {
        camList.innerHTML = '<div class="tree-cam muted">No channels</div>';
      } else {
        for (const c of cams) {
          const row = document.createElement('div');
          row.className = 'tree-cam';
          row.innerHTML = `
            <span class="status-dot ${c.online ? 'online' : 'offline'}"></span>
            <span class="tree-cam-name"></span>
            <span class="tree-cam-ch">Ch ${c.channel}</span>
          `;
          row.querySelector('.tree-cam-name').textContent = c.name;
          row.addEventListener('click', () => playCamera(c));
          camList.appendChild(row);
        }
      }
      container.appendChild(el);
    }

    if (rendered === 0) {
      container.innerHTML = '<div class="muted" style="padding:16px;text-align:center;">No devices or cameras found.<br/>Configure credentials in Settings.</div>';
    }
  }

  $('#tree-search-input').addEventListener('input', renderDeviceTree);

  // -------------------------------------------------------------------------
  // Playback
  // -------------------------------------------------------------------------
  function renderPlaybackSelectors() {
    const sel = $('#pb-camera');
    const prev = sel.value;
    sel.innerHTML = '<option value="">Select camera…</option>';
    for (const c of state.cameras) {
      const opt = document.createElement('option');
      opt.value = c.id;
      opt.textContent = c.name;
      sel.appendChild(opt);
    }
    if (prev && state.cameras.some((c) => c.id === prev)) sel.value = prev;
    if (!$('#pb-date').value) {
      $('#pb-date').value = new Date().toISOString().slice(0, 10);
    }
  }

  function getSelectedPbCamera() {
    const id = $('#pb-camera').value;
    return state.cameras.find((c) => c.id === id) || null;
  }

  function getPbRangeIso() {
    const d = $('#pb-date').value || new Date().toISOString().slice(0, 10);
    const f = $('#pb-from').value || '00:00';
    const t = $('#pb-to').value || '23:59';
    return {
      startIso: new Date(`${d}T${f}:00`).toISOString(),
      endIso: new Date(`${d}T${t}:59`).toISOString(),
    };
  }

  function stopPlayback() {
    if (state.hlsPb) {
      state.hlsPb.destroy();
      state.hlsPb = null;
    }
    const v = $('#pb-video');
    v.pause();
    v.removeAttribute('src');
    v.load();
    if (state.jsPb) state.jsPb.JS_Stop(0);
  }

  async function startPlayback(camera, startIso, endIso, targetType = 0, playbackUri = '') {
    setStatus('#pb-status', `Requesting playback for ${camera.name}…`);
    try {
      const stream = await api('/api/stream/playback', {
        method: 'POST',
        body: JSON.stringify({ camera, startIso, endIso, targetType, playbackUri }),
      });
      stopPlayback();
      if (stream.engine === 'hls') {
        $('#pb-hls-wrap').classList.remove('hidden');
        $('#jsplugin-pb').classList.add('hidden');
        const v = $('#pb-video');
        v.muted = !state.pbAudioOn;
        state.hlsPb = attachHls(v, stream.url, (err) => setStatus('#pb-status', err, true));
        $('#pb-label').textContent = `${camera.name} (Playback)`;
      } else {
        $('#pb-hls-wrap').classList.add('hidden');
        $('#jsplugin-pb').classList.remove('hidden');
        if (!state.jsPb) {
          state.jsPb = new window.JSPlugin({ szId: 'jsplugin-pb', szBasePath: '/websdk', iCurrentSplit: 1, iMaxSplit: 1 });
        }
        await state.jsPb.JS_Play(stream.accessUrl, {
          playURL: stream.rtspUrl,
          mode: 1,
          auth: stream.auth,
        }, 0, startIso, endIso);
      }
      setStatus('#pb-status', `Playing ${camera.name}`);
    } catch (e) {
      setStatus('#pb-status', `Playback error: ${e.message}`, true);
    }
  }

  $('#btn-pb-search').addEventListener('click', async () => {
    const cam = getSelectedPbCamera();
    if (!cam) return setStatus('#pb-status', 'Please select a camera first', true);
    const { startIso, endIso } = getPbRangeIso();
    setStatus('#pb-status', 'Searching recordings…');
    try {
      const { segments = [] } = await api('/api/recordings/search', {
        method: 'POST',
        body: JSON.stringify({ camera: cam, startIso, endIso }),
      });
      const panel = $('#pb-segments-panel');
      const list = $('#pb-segments');
      list.innerHTML = '';
      panel.classList.toggle('hidden', segments.length === 0);
      for (const seg of segments) {
        const row = document.createElement('div');
        row.className = 'segment-row';
        const sTxt = new Date(seg.startTime).toLocaleTimeString();
        const eTxt = new Date(seg.endTime).toLocaleTimeString();
        row.innerHTML = `<div><div>${sTxt} – ${eTxt}</div><div class="muted">${seg.codecType || 'Track ' + seg.trackId}</div></div><span>▶</span>`;
        row.addEventListener('click', () => startPlayback(cam, seg.startTime, seg.endTime, seg.targetType, seg.playbackUri));
        list.appendChild(row);
      }
      setStatus('#pb-status', `Found ${segments.length} recording segment(s)`);
    } catch (e) {
      setStatus('#pb-status', `Search error: ${e.message}`, true);
    }
  });

  $('#btn-pb-play').addEventListener('click', () => {
    const cam = getSelectedPbCamera();
    if (!cam) return setStatus('#pb-status', 'Please select a camera first', true);
    const { startIso, endIso } = getPbRangeIso();
    startPlayback(cam, startIso, endIso);
  });

  $('#btn-pb-stop').addEventListener('click', stopPlayback);
  $('#btn-pb-audio').addEventListener('click', () => {
    state.pbAudioOn = !state.pbAudioOn;
    $('#btn-pb-audio').textContent = state.pbAudioOn ? '🔊' : '🔇';
    $('#pb-video').muted = !state.pbAudioOn;
  });
  $('#btn-pb-snap').addEventListener('click', () => {
    const v = $('#pb-video');
    if (v && v.videoWidth > 0) {
      const c = document.createElement('canvas');
      c.width = v.videoWidth;
      c.height = v.videoHeight;
      c.getContext('2d').drawImage(v, 0, 0);
      const a = document.createElement('a');
      a.href = c.toDataURL('image/jpeg', 0.92);
      a.download = `playback_snap_${Date.now()}.jpg`;
      a.click();
    }
  });

  // -------------------------------------------------------------------------
  // Devices Management
  // -------------------------------------------------------------------------
  function renderDevicesPage() {
    const areaSel = $('#dev-area');
    areaSel.innerHTML = '<option value="">-- Select Site / Area --</option>';
    for (const a of state.areas) {
      const opt = document.createElement('option');
      opt.value = a.id;
      opt.textContent = a.name;
      areaSel.appendChild(opt);
    }
    $('#dev-count').textContent = String(state.devices.length);
    const table = $('#device-table');
    table.innerHTML = '';
    if (state.devices.length === 0) {
      table.innerHTML = '<div class="muted">No devices found.</div>';
      return;
    }
    for (const d of state.devices) {
      const row = document.createElement('div');
      row.className = 'device-row';
      row.innerHTML = `
        <div style="display:flex;align-items:center;gap:10px;">
          <span class="status-dot ${d.online ? 'online' : 'offline'}"></span>
          <div>
            <div class="tree-dev-name"></div>
            <div class="muted"></div>
          </div>
        </div>
        <button class="btn btn-danger">Delete</button>
      `;
      row.querySelector('.tree-dev-name').textContent = d.name || d.serialNo;
      row.querySelector('.muted').textContent = `${d.serialNo}${d.model ? ' · ' + d.model : ''}`;
      row.querySelector('.btn-danger').addEventListener('click', async () => {
        if (!confirm(`Delete device ${d.name || d.serialNo}?`)) return;
        try {
          await api('/api/devices/delete', {
            method: 'POST',
            body: JSON.stringify({ deviceId: d.id, category: d.category }),
          });
          await loadInventory();
        } catch (e) {
          alert(`Delete failed: ${e.message}`);
        }
      });
      table.appendChild(row);
    }
  }

  $('#btn-dev-add').addEventListener('click', async () => {
    const status = $('#dev-add-status');
    status.textContent = 'Adding device…';
    try {
      const res = await api('/api/devices/add', {
        method: 'POST',
        body: JSON.stringify({
          name: $('#dev-name').value.trim(),
          serialNo: $('#dev-serial').value.trim(),
          verifyCode: $('#dev-code').value.trim(),
          areaId: $('#dev-area').value,
        }),
      });
      status.textContent = res.message || (res.ok ? 'Added!' : 'Failed');
      if (res.ok) {
        $('#dev-name').value = '';
        $('#dev-serial').value = '';
        $('#dev-code').value = '';
        await loadInventory();
      }
    } catch (e) {
      status.textContent = `Error: ${e.message}`;
    }
  });
  $('#btn-dev-refresh').addEventListener('click', loadInventory);

  // -------------------------------------------------------------------------
  // Real-Time Alerts (SSE)
  // -------------------------------------------------------------------------
  function renderAlerts() {
    const unread = state.alerts.filter((a) => !a.read).length;
    const badge = $('#alert-badge');
    badge.textContent = String(unread);
    badge.classList.toggle('hidden', unread === 0);

    const list = $('#alert-list');
    list.innerHTML = '';
    if (state.alerts.length === 0) {
      list.innerHTML = '<div class="muted" style="text-align:center;padding:32px;">No alerts received yet</div>';
      return;
    }
    for (const ev of state.alerts) {
      const row = document.createElement('div');
      row.className = `alert-row${ev.read ? '' : ' unread'}`;
      row.innerHTML = `
        <div>
          <div><strong></strong> — <span class="al-cam"></span> (Ch ${ev.channelId})</div>
          <div class="muted al-meta"></div>
        </div>
        <button class="btn btn-outline">▶ Playback</button>
      `;
      row.querySelector('strong').textContent = ev.type;
      row.querySelector('.al-cam').textContent = ev.cameraName;
      row.querySelector('.al-meta').textContent = `${new Date(ev.time).toLocaleString()}${ev.description ? ' · ' + ev.description : ''}`;
      row.querySelector('button').addEventListener('click', () => {
        ev.read = true;
        renderAlerts();
        const cam =
          state.cameras.find((c) => c.deviceSerial === ev.deviceSerial && c.channel === ev.channelId) ||
          state.cameras.find((c) => c.deviceSerial === ev.deviceSerial) ||
          state.cameras[0];
        if (!cam) return;
        const t = new Date(ev.time);
        const start = new Date(t.getTime() - 30000);
        const end = new Date(t.getTime() + 60000);
        $('#pb-camera').value = cam.id;
        switchTab('playback');
        startPlayback(cam, start.toISOString(), end.toISOString());
      });
      list.appendChild(row);
    }
  }

  function connectAlertsSse() {
    const es = new EventSource('/api/alerts/stream');
    es.addEventListener('status', (e) => {
      const st = JSON.parse(e.data);
      const chip = $('#alert-conn-chip');
      chip.textContent = st.connected ? 'Subscribed' : 'Disconnected';
      chip.classList.toggle('chip-ok', !!st.connected);
      $('#alert-hb').textContent = st.lastHeartbeat ? `HB ${new Date(st.lastHeartbeat).toLocaleTimeString()}` : '';
      const errEl = $('#alert-error');
      errEl.textContent = st.lastError || '';
      errEl.classList.toggle('hidden', !st.lastError);
    });
    es.addEventListener('alert', (e) => {
      const ev = JSON.parse(e.data);
      state.alerts.unshift(ev);
      if (state.alerts.length > 500) state.alerts.length = 500;
      renderAlerts();
      if (window.Notification && Notification.permission === 'granted') {
        new Notification(`${ev.type} — ${ev.cameraName}`, { body: ev.description || new Date(ev.time).toLocaleString() });
      }
    });
  }

  $('#btn-alert-notify').addEventListener('click', () => {
    if (window.Notification) Notification.requestPermission();
  });
  $('#btn-alert-reconnect').addEventListener('click', () => api('/api/alerts/reconnect', { method: 'POST' }));
  $('#btn-alert-read').addEventListener('click', async () => {
    await api('/api/alerts/mark-read', { method: 'POST' });
    state.alerts.forEach((a) => (a.read = true));
    renderAlerts();
  });

  // -------------------------------------------------------------------------
  // Settings
  // -------------------------------------------------------------------------
  let selectedMode = 'hikPartnerPro';
  let selectedQuality = 'sub';

  function updateModeFields(mode) {
    selectedMode = mode;
    $$('#mode-selector button').forEach((b) => b.classList.toggle('active', b.dataset.mode === mode));
    ['hikPartnerPro', 'hikConnectTeams', 'deviceGateway'].forEach((m) => {
      $(`#fields-${m}`).classList.toggle('hidden', m !== mode);
    });
    const labels = {
      hikPartnerPro: 'Hik-Partner Pro',
      hikConnectTeams: 'Hik-Connect Teams',
      deviceGateway: 'DeviceGateway',
    };
    $('#mode-chip').textContent = labels[mode] || mode;
  }

  $$('#mode-selector button').forEach((b) => b.addEventListener('click', () => updateModeFields(b.dataset.mode)));
  $$('#quality-selector button').forEach((b) => {
    b.addEventListener('click', () => {
      selectedQuality = b.dataset.quality;
      $$('#quality-selector button').forEach((x) => x.classList.toggle('active', x.dataset.quality === selectedQuality));
    });
  });

  async function loadSettings() {
    state.settings = await api('/api/settings');
    updateModeFields(state.settings.mode || 'hikPartnerPro');
    selectedQuality = state.settings.streamType || 'sub';
    $$('#quality-selector button').forEach((x) => x.classList.toggle('active', x.dataset.quality === selectedQuality));
    $('#s-hppAppKey').value = state.settings.hppAppKey || '';
    $('#s-hppSecretKey').value = state.settings.hppSecretKey || '';
    $('#s-hctRegionUrl').value = state.settings.hctRegionUrl || 'https://isgp-team.hikcentralconnect.com';
    $('#s-hctAppKey').value = state.settings.hctAppKey || '';
    $('#s-hctSecretKey').value = state.settings.hctSecretKey || '';
    $('#s-hctStreamCode').value = state.settings.hctStreamCode || '';
    $('#s-gatewayUrl').value = state.settings.gatewayUrl || 'http://127.0.0.1:80';
    $('#s-wsUrl').value = state.settings.wsUrl || 'ws://127.0.0.1:7681';
    $('#s-username').value = state.settings.username || 'admin';
    $('#s-password').value = state.settings.password || '';
  }

  $('#btn-save-settings').addEventListener('click', async () => {
    const st = $('#settings-status');
    st.textContent = 'Saving…';
    try {
      await api('/api/settings', {
        method: 'POST',
        body: JSON.stringify({
          mode: selectedMode,
          streamType: selectedQuality,
          hppAppKey: $('#s-hppAppKey').value.trim(),
          hppSecretKey: $('#s-hppSecretKey').value.trim(),
          hctRegionUrl: $('#s-hctRegionUrl').value,
          hctAppKey: $('#s-hctAppKey').value.trim(),
          hctSecretKey: $('#s-hctSecretKey').value.trim(),
          hctStreamCode: $('#s-hctStreamCode').value.trim(),
          gatewayUrl: $('#s-gatewayUrl').value.trim(),
          wsUrl: $('#s-wsUrl').value.trim(),
          username: $('#s-username').value.trim(),
          password: $('#s-password').value,
        }),
      });
      st.textContent = 'Saved & reconnecting…';
      await loadInventory();
      st.textContent = 'Connected!';
    } catch (e) {
      st.textContent = `Error: ${e.message}`;
    }
  });

  // -------------------------------------------------------------------------
  // Inventory Loader & Init
  // -------------------------------------------------------------------------
  async function loadInventory() {
    const errEl = $('#inventory-error');
    try {
      const inv = await api('/api/inventory');
      state.areas = inv.areas || [];
      state.devices = inv.devices || [];
      state.cameras = inv.cameras || [];
      errEl.classList.add('hidden');
      errEl.textContent = '';
    } catch (e) {
      errEl.textContent = e.message;
      errEl.classList.remove('hidden');
    }
    renderDeviceTree();
    renderPlaybackSelectors();
    renderDevicesPage();
  }

  async function init() {
    renderLiveGrid();
    await loadSettings();
    const alertData = await api('/api/alerts').catch(() => ({ events: [] }));
    state.alerts = alertData.events || [];
    renderAlerts();
    connectAlertsSse();
    await loadInventory();
  }

  init();
})();

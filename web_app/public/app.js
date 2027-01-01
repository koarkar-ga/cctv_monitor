(() => {
  'use strict';

  const state = {
    user: null,
    settings: {},
    areas: [],
    allDevices: [],
    devices: [],
    cameras: [],
    alerts: [],
    users: [],
    channelLayout: 4, // 1, 4, 9 (max 9 per screen)
    pagedCameras: [],
    pagedDeviceName: '',
    currentPage: 0,
    selectedSlot: 0,
    bwBytesWindow: 0,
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
    const count = state.channelLayout;
    grid.className = `video-grid grid-${count}`;
    const existing = grid.children.length;

    if (existing !== count) {
      stopAllHlsLive();
      grid.innerHTML = '';
      for (let i = 0; i < count; i++) {
        const cell = document.createElement('div');
        cell.className = `video-cell${i === state.selectedSlot ? ' selected' : ''}`;
        cell.dataset.slot = String(i);
        cell.innerHTML = `
          <div class="cell-header" id="cell-label-${i}">Win #${i + 1}</div>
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
      hls.on(window.Hls.Events.FRAG_LOADED, (_, d) => {
        const bytes = d?.frag?.stats?.total || d?.stats?.total || 0;
        if (bytes > 0) state.bwBytesWindow += bytes;
      });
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

  setInterval(() => {
    const kbps = state.bwBytesWindow / 1024;
    state.bwBytesWindow = 0;
    const mbps = (kbps * 8) / 1024;
    const el = $('#live-bw-chip');
    if (el) {
      el.textContent = mbps >= 1
        ? `↓ ${mbps.toFixed(2)} Mbps (${kbps.toFixed(0)} KB/s)`
        : `↓ ${kbps.toFixed(1)} KB/s`;
    }
  }, 1000);

  function ensureJsPluginLive() {
    if (state.jsLive) return state.jsLive;
    if (typeof window.JSPlugin !== 'function') {
      throw new Error('Hikvision JSPlugin WebSDK not loaded');
    }
    state.jsLive = new window.JSPlugin({
      szId: 'jsplugin-live',
      szBasePath: '/websdk',
      iCurrentSplit: Math.min(4, Math.ceil(Math.sqrt(state.channelLayout))),
      iMaxSplit: 4,
      oStyle: { borderSelect: '#d32f2f' },
    });
    return state.jsLive;
  }

  function useJsPluginSurface(enable) {
    $('#hls-grid').classList.toggle('hidden', enable);
    $('#jsplugin-live').classList.toggle('hidden', !enable);
  }

  async function playCameraInSlot(cam, slot) {
    const stream = await api('/api/stream/live', {
      method: 'POST',
      body: JSON.stringify(cam),
    });
    if (stream.engine === 'hls') {
      useJsPluginSurface(false);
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
      }, slot);
    }
  }

  async function playCamera(cam) {
    setStatus('#live-status', `Requesting live stream for ${cam.name}…`);
    try {
      await playCameraInSlot(cam, state.selectedSlot);
      setStatus('#live-status', `Window #${state.selectedSlot + 1}: ${cam.name}`);
    } catch (e) {
      setStatus('#live-status', `Failed to start ${cam.name}: ${e.message}`, true);
    }
  }

  function totalPages() {
    if (!state.pagedCameras.length) return 1;
    return Math.max(1, Math.ceil(state.pagedCameras.length / state.channelLayout));
  }

  function updateSlideControls() {
    const pages = totalPages();
    const hasPages = state.pagedCameras.length > 0 && pages > 1;
    $('#slide-controls').classList.toggle('hidden', !hasPages);
    if (!hasPages) return;
    const start = state.currentPage * state.channelLayout + 1;
    const end = Math.min((state.currentPage + 1) * state.channelLayout, state.pagedCameras.length);
    $('#slide-page-chip').textContent = `Screen ${state.currentPage + 1}/${pages} (Ch ${start}–${end})`;
    $('#btn-slide-prev').disabled = state.currentPage <= 0;
    $('#btn-slide-next').disabled = state.currentPage >= pages - 1;
  }

  async function playCurrentPage() {
    const startIdx = state.currentPage * state.channelLayout;
    const endIdx = Math.min(startIdx + state.channelLayout, state.pagedCameras.length);
    const slice = state.pagedCameras.slice(startIdx, endIdx);
    updateSlideControls();
    stopAllHlsLive();
    if (state.jsLive) state.jsLive.JS_StopRealPlayAll();
    setStatus('#live-status', `Screen ${state.currentPage + 1}/${totalPages()} · Starting Ch ${startIdx + 1}–${endIdx} on ${state.pagedDeviceName}…`);
    let ok = 0;
    let lastErr = '';
    for (let i = 0; i < slice.length; i++) {
      try {
        await playCameraInSlot(slice[i], i);
        ok++;
      } catch (e) {
        lastErr = e.message;
      }
    }
    setStatus(
      '#live-status',
      ok === 0 && lastErr
        ? `Failed to start ${state.pagedDeviceName}: ${lastErr}`
        : `Screen ${state.currentPage + 1}/${totalPages()} · Playing ${ok}/${slice.length} (Ch ${startIdx + 1}–${endIdx}) on ${state.pagedDeviceName}`,
      ok === 0 && !!lastErr
    );
  }

  async function playAllDeviceChannels(node) {
    const cams = (node.cameras || []).slice(0, 32);
    if (cams.length === 0) return;
    const best = cams.length <= 1 ? 1 : (cams.length <= 4 ? 4 : 9);
    state.channelLayout = best;
    state.pagedCameras = cams;
    state.pagedDeviceName = node.name;
    state.currentPage = 0;
    state.selectedSlot = 0;
    $('#layout-select').value = String(best);
    renderLiveGrid();
    await playCurrentPage();
  }

  $('#btn-slide-prev').addEventListener('click', () => {
    if (state.currentPage > 0) {
      state.currentPage--;
      playCurrentPage();
    }
  });
  $('#btn-slide-next').addEventListener('click', () => {
    if (state.currentPage < totalPages() - 1) {
      state.currentPage++;
      playCurrentPage();
    }
  });

  // Live toolbar controls
  $('#layout-select').addEventListener('change', (e) => {
    state.channelLayout = Math.min(9, Number(e.target.value));
    if (state.selectedSlot >= state.channelLayout) state.selectedSlot = 0;
    if (state.currentPage >= totalPages()) state.currentPage = 0;
    renderLiveGrid();
    updateSlideControls();
    if (state.jsLive) state.jsLive.JS_ArrangeWindow(Math.min(3, Math.ceil(Math.sqrt(state.channelLayout))));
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
          ${cams.length > 0 ? '<button class="play-all-btn" title="Play All Channels">▶ All</button>' : ''}
          <span class="tree-chevron">${collapsed ? '▶' : '▼'}</span>
        </div>
        <div class="tree-cameras ${collapsed ? 'hidden' : ''}"></div>
      `;
      el.querySelector('.tree-dev-name').textContent = node.name;
      el.querySelector('.tree-dev-sub').textContent = `${node.subtitle ? node.subtitle + ' · ' : ''}${cams.length} ch`;

      const playAllBtn = el.querySelector('.play-all-btn');
      if (playAllBtn) {
        playAllBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          playAllDeviceChannels({ ...node, cameras: cams });
        });
      }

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
        <button class="btn btn-outline">Edit</button>
      `;
      row.querySelector('.tree-dev-name').textContent = d.name || d.serialNo;
      row.querySelector('.muted').textContent = `${d.serialNo}${d.model ? ' · ' + d.model : ''}`;
      row.querySelector('.btn-outline').addEventListener('click', async () => {
        const nextName = prompt(`Edit device name (${d.serialNo}):`, d.name || d.serialNo);
        if (!nextName || !nextName.trim()) return;
        try {
          await api('/api/devices/edit', {
            method: 'POST',
            body: JSON.stringify({ deviceId: d.id, serialNo: d.serialNo, newName: nextName.trim() }),
          });
          await loadInventory();
        } catch (e) {
          alert(`Edit failed: ${e.message}`);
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
  function friendlyAlertType(t) {
    const k = String(t || '').toLowerCase();
    if (k === 'vmd' || k === 'motiondetect') return 'Motion Detection';
    if (k === 'linedetection') return 'Line Crossing';
    if (k === 'fielddetection') return 'Intrusion Detection';
    if (k === 'videoloss') return 'Video Loss';
    return t || 'Alarm Event';
  }

  function showToastCard(ev) {
    const box = $('#toast-container');
    if (!box) return;
    const card = document.createElement('div');
    card.className = 'toast-card';
    card.innerHTML = `
      <div style="display:flex;justify-content:space-between;align-items:center;gap:8px;">
        <strong>🔔 ${friendlyAlertType(ev.type)} · Ch ${ev.channelId}</strong>
        <button class="icon-btn" style="padding:2px 6px;font-size:11px;">✕</button>
      </div>
      <div class="muted" style="margin-top:4px;">${ev.deviceSerial || ev.cameraName} · ${new Date(ev.time).toLocaleTimeString()}</div>
    `;
    const dismiss = () => {
      card.classList.add('fading-out');
      setTimeout(() => card.remove(), 350);
    };
    card.querySelector('button').addEventListener('click', dismiss);
    box.prepend(card);
    setTimeout(dismiss, 5500);
  }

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
      const card = document.createElement('div');
      card.className = `alert-card${ev.read ? '' : ' unread'}`;
      card.innerHTML = `
        <div>
          <div style="display:flex;align-items:center;gap:8px;flex-wrap:wrap;">
            <strong></strong>
            <span class="chip" style="padding:1px 8px;font-size:11px;">Ch ${ev.channelId}</span>
            <span class="muted al-cam"></span>
          </div>
          <div class="muted al-meta" style="margin-top:4px;"></div>
        </div>
        <div style="display:flex;gap:6px;align-items:center;">
          <button class="btn btn-outline btn-pb">▶ Playback</button>
          <button class="icon-btn btn-dismiss" title="Dismiss">✕</button>
        </div>
      `;
      card.querySelector('strong').textContent = friendlyAlertType(ev.type);
      card.querySelector('.al-cam').textContent = ev.deviceSerial || ev.cameraName;
      card.querySelector('.al-meta').textContent = `${new Date(ev.time).toLocaleString()}${ev.description ? ' · ' + ev.description : ''}`;
      card.querySelector('.btn-pb').addEventListener('click', () => {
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
      card.querySelector('.btn-dismiss').addEventListener('click', () => {
        card.classList.add('fading-out');
        setTimeout(() => {
          state.alerts = state.alerts.filter((a) => a.id !== ev.id);
          renderAlerts();
        }, 280);
      });
      list.appendChild(card);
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
      if (state.settings.notificationsEnabled) {
        showToastCard(ev);
        if (window.Notification && Notification.permission === 'granted') {
          new Notification(`${friendlyAlertType(ev.type)} — ${ev.cameraName}`, { body: ev.description || new Date(ev.time).toLocaleString() });
        }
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
    $('#s-notificationsEnabled').checked = !!state.settings.notificationsEnabled;
  }

  $('#s-notificationsEnabled').addEventListener('change', async () => {
    const notifOn = $('#s-notificationsEnabled').checked;
    state.settings.notificationsEnabled = notifOn;
    if (notifOn && window.Notification && Notification.permission === 'default') {
      Notification.requestPermission();
    }
    try {
      await api('/api/settings', {
        method: 'POST',
        body: JSON.stringify({ notificationsEnabled: notifOn }),
      });
      $('#settings-status').textContent = notifOn ? 'Notifications enabled' : 'Notifications disabled';
    } catch (e) {
      $('#settings-status').textContent = `Error: ${e.message}`;
    }
  });

  $('#btn-save-settings').addEventListener('click', async () => {
    const st = $('#settings-status');
    st.textContent = 'Saving…';
    try {
      const notifOn = $('#s-notificationsEnabled').checked;
      if (notifOn && window.Notification && Notification.permission === 'default') {
        Notification.requestPermission();
      }
      await api('/api/settings', {
        method: 'POST',
        body: JSON.stringify({
          mode: selectedMode,
          streamType: selectedQuality,
          notificationsEnabled: notifOn,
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
      state.settings.notificationsEnabled = notifOn;
      st.textContent = 'Saved & reconnecting…';
      await loadInventory();
      st.textContent = 'Connected!';
    } catch (e) {
      st.textContent = `Error: ${e.message}`;
    }
  });

  // -------------------------------------------------------------------------
  // MS Dashboard Auth & CCTV Users Management
  // -------------------------------------------------------------------------
  function isAdminUser() {
    return !!(state.user && (state.user.role === 'admin' || state.user.is_ho_admin));
  }

  function canAccessDevice(serial) {
    if (!state.user || isAdminUser()) return true;
    const list = state.user.allowed_devices || [];
    return list.length === 0 || list.includes(serial);
  }

  function applyAuthUi() {
    const loggedIn = !!state.user;
    $('#login-overlay').classList.toggle('hidden', loggedIn);
    if (!loggedIn) return;
    $('#user-label').textContent = state.user.username || 'Logout';
    $('#settings-user-title').textContent = `${state.user.username}${state.user.full_name ? ' (' + state.user.full_name + ')' : ''}`;
    $('#settings-user-sub').textContent = `Role: ${String(state.user.role || 'viewer').toUpperCase()} · MS Dashboard Session`;
    const admin = isAdminUser();
    $$('.admin-only').forEach((el) => el.classList.toggle('hidden', !admin));
    const pbBtn = $('.nav-btn[data-tab="playback"]');
    if (pbBtn) pbBtn.classList.toggle('hidden', !admin && state.user.can_playback === false);
  }

  async function doLogin() {
    const errEl = $('#login-error');
    errEl.classList.add('hidden');
    try {
      const res = await api('/api/auth/login', {
        method: 'POST',
        body: JSON.stringify({
          username: $('#login-user').value.trim(),
          password: $('#login-pass').value.trim(),
        }),
      });
      state.user = res.user;
      localStorage.setItem('ms_cctv_user', JSON.stringify(state.user));
      applyAuthUi();
      await loadInventory();
      if (isAdminUser()) await loadUsers();
    } catch (e) {
      errEl.textContent = e.message;
      errEl.classList.remove('hidden');
    }
  }

  $('#btn-login').addEventListener('click', doLogin);
  $('#login-pass').addEventListener('keydown', (e) => { if (e.key === 'Enter') doLogin(); });
  function performLogout() {
    state.user = null;
    localStorage.removeItem('ms_cctv_user');
    stopAllHlsLive();
    stopPlayback();
    applyAuthUi();
  }
  $('#btn-logout').addEventListener('click', performLogout);
  $('#btn-settings-logout').addEventListener('click', performLogout);

  function renderUserDeviceChecks() {
    const box = $('#u-device-checks');
    if (!box) return;
    box.innerHTML = '';
    for (const d of state.allDevices) {
      const lbl = document.createElement('label');
      lbl.style.flexDirection = 'row';
      lbl.style.alignItems = 'center';
      lbl.style.gap = '6px';
      lbl.innerHTML = `<input type="checkbox" value="${d.serialNo}" /><span>${d.name} (${d.serialNo})</span>`;
      box.appendChild(lbl);
    }
  }

  async function loadUsers() {
    if (!isAdminUser()) return;
    try {
      const { users = [] } = await api('/api/users');
      state.users = users;
      $('#users-count').textContent = String(users.length);
      const table = $('#users-table');
      table.innerHTML = '';
      if (users.length === 0) {
        table.innerHTML = '<div class="muted">No CCTV user accounts yet.</div>';
        return;
      }
      for (const u of users) {
        const row = document.createElement('div');
        row.className = 'device-row';
        const scope = u.role === 'admin' || !(u.allowed_devices?.length) ? 'All Devices' : `${u.allowed_devices.length} device(s)`;
        row.innerHTML = `
          <div>
            <div class="tree-dev-name"></div>
            <div class="muted"></div>
          </div>
          <button class="btn btn-outline">${u.is_active === false ? 'Enable' : 'Disable'}</button>
        `;
        row.querySelector('.tree-dev-name').textContent = `${u.username}${u.full_name ? ' (' + u.full_name + ')' : ''}`;
        row.querySelector('.muted').textContent = `Role: ${String(u.role || 'viewer').toUpperCase()} · Access: ${scope} · Playback: ${u.can_playback !== false ? 'Yes' : 'No'} · ${u.is_active === false ? 'Disabled' : 'Active'}`;
        row.querySelector('button').addEventListener('click', async () => {
          await api('/api/users', {
            method: 'PATCH',
            body: JSON.stringify({
              id: u.id,
              full_name: u.full_name || '',
              role: u.role || 'viewer',
              allowed_devices: u.allowed_devices || [],
              can_playback: u.can_playback !== false,
              is_active: u.is_active === false,
            }),
          });
          await loadUsers();
        });
        table.appendChild(row);
      }
    } catch {}
  }

  $('#btn-user-create').addEventListener('click', async () => {
    const st = $('#u-create-status');
    st.textContent = 'Creating…';
    try {
      const checked = $$('#u-device-checks input:checked').map((i) => i.value);
      await api('/api/users', {
        method: 'POST',
        body: JSON.stringify({
          username: $('#u-username').value.trim(),
          password: $('#u-password').value.trim(),
          full_name: $('#u-fullname').value.trim(),
          role: $('#u-role').value,
          can_playback: $('#u-playback').checked,
          allowed_devices: $('#u-role').value === 'admin' ? [] : checked,
        }),
      });
      $('#u-username').value = '';
      $('#u-password').value = '';
      $('#u-fullname').value = '';
      st.textContent = 'Created!';
      await loadUsers();
    } catch (e) {
      st.textContent = `Error: ${e.message}`;
    }
  });
  $('#btn-users-refresh').addEventListener('click', loadUsers);

  // -------------------------------------------------------------------------
  // Inventory Loader & Init
  // -------------------------------------------------------------------------
  async function loadInventory() {
    const errEl = $('#inventory-error');
    try {
      const inv = await api('/api/inventory');
      state.areas = inv.areas || [];
      state.allDevices = inv.devices || [];
      state.devices = state.allDevices.filter((d) => canAccessDevice(d.serialNo));
      state.cameras = (inv.cameras || []).filter((c) => canAccessDevice(c.deviceSerial));
      errEl.classList.add('hidden');
      errEl.textContent = '';
    } catch (e) {
      errEl.textContent = e.message;
      errEl.classList.remove('hidden');
    }
    renderDeviceTree();
    renderPlaybackSelectors();
    renderDevicesPage();
    renderUserDeviceChecks();
  }

  async function init() {
    const splashSteps = $('#splash-steps');
    const logSplash = (html) => { if (splashSteps) splashSteps.innerHTML += `<div>${html}</div>`; };
    renderLiveGrid();
    await loadSettings();
    logSplash('✓ Settings loaded');
    try {
      const saved = localStorage.getItem('ms_cctv_user');
      if (saved) state.user = JSON.parse(saved);
    } catch {}
    logSplash(state.user ? `✓ Signed in as ${state.user.username}` : 'ℹ️ Not signed in — opening Login');
    const alertData = await api('/api/alerts').catch(() => ({ events: [] }));
    state.alerts = alertData.events || [];
    renderAlerts();
    connectAlertsSse();
    if (state.user) {
      logSplash('⏳ Checking Hik-Partner Pro API & devices…');
      await loadInventory();
      logSplash(`✓ Loaded ${state.devices.length} device(s), ${state.cameras.length} camera(s)`);
      if (isAdminUser()) await loadUsers();
      switchTab('live');
    }
    applyAuthUi();
    setTimeout(() => $('#splash-overlay')?.classList.add('hidden'), 350);
  }

  init();
})();

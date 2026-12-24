/* Jarvis Pod UI. ES5 only (iOS 10 WKWebView): no arrow functions, let/const, ?., ??, spread, template literals. */
(function () {
  'use strict';

  var $ = function (id) { return document.getElementById(id); };
  var S = { playing: false, shuffle: false, repeat: 0, index: -1, duration: 0, t: 0, level: 0, count: 0, art: '' };
  var tracks = [];            // [title, artist, duration]
  var server = { on: false, url: '', pin: '' };
  var dragging = false;

  function post(cmd, v) {
    try { window.webkit.messageHandlers.jp.postMessage({ cmd: cmd, v: v }); } catch (e) {}
  }

  function fmt(s) {
    s = Math.max(0, Math.floor(s || 0));
    var m = Math.floor(s / 60), r = s % 60;
    return m + ':' + (r < 10 ? '0' : '') + r;
  }

  /* ---------- bridge ---------- */
  window.JP = {
    recv: function (m) {
      if (m.type === 'state') {
        var changedTrack = (m.index !== S.index);
        S.playing = m.playing; S.shuffle = m.shuffle; S.repeat = m.repeat; S.index = m.index;
        S.duration = m.duration; S.count = m.count;
        if (m.art !== S.art) { S.art = m.art; loadArt(m.art); }
        $('title').textContent = m.title || 'No track';
        $('artist').textContent = m.artist || (m.count ? 'Pick a track' : 'Add music to begin');
        $('tDur').textContent = fmt(m.duration);
        $('tracksCount').textContent = String(m.count);
        if (changedTrack) markCurrent();
        renderControls();
      } else if (m.type === 'list') {
        tracks = m.tracks || [];
        $('tracksCount').textContent = String(tracks.length);
        renderList();
      } else if (m.type === 'tick') {
        S.t = m.t; S.level = m.l;
        if (!dragging) paintSeek(S.duration > 0 ? S.t / S.duration : 0);
        $('tCur').textContent = fmt(S.t);
      } else if (m.type === 'server') {
        server = { on: m.on, url: m.url, pin: m.pin };
        renderServer();
      }
    }
  };

  /* ---------- icons: inline SVG so iOS never swaps in emoji glyphs ---------- */
  var SV = '<svg viewBox="0 0 24 24" aria-hidden="true">', ST = ' fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"';
  var ICON = {
    prev: SV + '<path d="M6 5h2.4v14H6zM20 5v14L9.5 12z" fill="currentColor"/></svg>',
    next: SV + '<path d="M15.6 5H18v14h-2.4zM4 5v14l10.5-7z" fill="currentColor"/></svg>',
    play: SV + '<path d="M7 4.5v15l12.5-7.5z" fill="currentColor"/></svg>',
    pause: SV + '<path d="M6 4.5h4v15H6zM14 4.5h4v15h-4z" fill="currentColor"/></svg>',
    close: SV + '<path d="M6 6l12 12M18 6L6 18"' + ST + '/></svg>',
    shuffle: SV + '<path d="M3 7h3.5c3.5 0 5 10 9 10H18M3 17h3.5c1.5 0 2.6-1 3.5-2.5M13.5 9.5C14.4 8 15.5 7 17 7h1"' + ST + '/><path d="M17.5 3.5L21 7l-3.5 3.5zM17.5 13.5L21 17l-3.5 3.5z" fill="currentColor"/></svg>',
    repeat: SV + '<path d="M4 12V10a3 3 0 013-3h11M20 12v2a3 3 0 01-3 3H6"' + ST + '/><path d="M16.5 3.5L20 7l-3.5 3.5zM7.5 13.5L4 17l3.5 3.5z" fill="currentColor"/></svg>',
    repeat1: SV + '<path d="M4 12V10a3 3 0 013-3h11M20 12v2a3 3 0 01-3 3H6"' + ST + '/><path d="M16.5 3.5L20 7l-3.5 3.5zM7.5 13.5L4 17l3.5 3.5z" fill="currentColor"/><path d="M11 10.5l1.6-1v6" stroke="currentColor" stroke-width="1.8" fill="none" stroke-linecap="round" stroke-linejoin="round"/></svg>',
    wifi: SV + '<path d="M2.5 9a14 14 0 0119 0M5.5 12.5a9.5 9.5 0 0113 0M8.8 16a5 5 0 016.4 0"' + ST + '/><circle cx="12" cy="19.4" r="1.6" fill="currentColor"/></svg>'
  };
  $('btnPrev').innerHTML = ICON.prev; $('btnNext').innerHTML = ICON.next;
  $('btnClose').innerHTML = ICON.close; $('btnShuffle').innerHTML = ICON.shuffle; $('btnServer').innerHTML = ICON.wifi;

  /* ---------- controls ---------- */
  function renderControls() {
    $('btnPlay').innerHTML = S.playing ? ICON.pause : ICON.play;
    document.body.className = S.playing ? '' : 'paused';
    $('statusTxt').textContent = S.playing ? 'PLAYING' : (S.index >= 0 ? 'PAUSED' : 'READY');
    $('btnShuffle').className = 'ctl sm' + (S.shuffle ? ' on' : '');
    var r = $('btnRepeat');
    r.className = 'ctl sm' + (S.repeat ? ' on' : '');
    r.innerHTML = S.repeat === 2 ? ICON.repeat1 : ICON.repeat;
  }

  function tap(id, fn) {
    var el = $(id), moved = false;
    el.addEventListener('touchstart', function () { moved = false; }, false);
    el.addEventListener('touchmove', function () { moved = true; }, false);
    el.addEventListener('click', function (e) { e.preventDefault(); fn(); }, false);
  }

  tap('btnPlay', function () { post('toggle'); });
  tap('orbWrap', function () { post('toggle'); });         // tap the orb to pause / play
  tap('btnNext', function () { post('next'); });
  tap('btnPrev', function () { post('prev'); });
  tap('btnShuffle', function () { post('shuffle'); });
  tap('btnRepeat', function () { post('repeat'); });

  /* ---------- seek bar ---------- */
  var seek = $('seek');
  function paintSeek(f) {
    f = Math.max(0, Math.min(1, f || 0));
    $('seekFill').style.width = (f * 100) + '%';
    $('seekKnob').style.left = (f * 100) + '%';
  }
  function fracFromTouch(e) {
    var t = e.touches && e.touches.length ? e.touches[0] : (e.changedTouches && e.changedTouches[0]);
    var rect = seek.getBoundingClientRect();
    return Math.max(0, Math.min(1, ((t ? t.clientX : 0) - rect.left) / rect.width));
  }
  seek.addEventListener('touchstart', function (e) { dragging = true; paintSeek(fracFromTouch(e)); e.preventDefault(); }, false);
  seek.addEventListener('touchmove', function (e) {
    var f = fracFromTouch(e); paintSeek(f); $('tCur').textContent = fmt(f * S.duration); e.preventDefault();
  }, false);
  seek.addEventListener('touchend', function (e) { var f = fracFromTouch(e); dragging = false; post('seek', f); }, false);
  seek.addEventListener('touchcancel', function () { dragging = false; }, false);

  /* ---------- track list drawer ---------- */
  var MAX_ROWS = 400;
  function esc(s) {
    return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  }
  var fp = '';                       /* selected playlist (folder); '' = all */
  function renderChips() {
    var names = [], counts = {}, i, p, h;
    for (i = 0; i < tracks.length; i++) {
      p = tracks[i][3] || '';
      if (!p) continue;
      if (!counts.hasOwnProperty(p)) { counts[p] = 0; names.push(p); }
      counts[p]++;
    }
    names.sort();
    if (!names.length) { $('pls').style.display = 'none'; return; }
    $('pls').style.display = 'block';
    h = '<span class="pl' + (fp === '' ? ' on' : '') + '" data-p="">ALL ' + tracks.length + '</span>';
    for (i = 0; i < names.length; i++) {
      h += '<span class="pl' + (fp === names[i] ? ' on' : '') + '" data-p="' + esc(names[i]) + '">' + esc(names[i].toUpperCase()) + ' ' + counts[names[i]] + '</span>';
    }
    $('pls').innerHTML = h;
  }
  $('pls').addEventListener('click', function (e) {
    var el = e.target;
    if (!el || !el.getAttribute || el.getAttribute('data-p') === null) return;
    fp = el.getAttribute('data-p');
    post('playlist', fp);
    renderChips(); renderList();
  }, false);
  function renderList() {
    var q = $('search').value.replace(/^\s+|\s+$/g, '').toLowerCase();
    var out = [], shown = 0, i, t;
    renderChips();
    for (i = 0; i < tracks.length && shown < MAX_ROWS; i++) {
      t = tracks[i];
      if (fp && (t[3] || '') !== fp) continue;
      if (q && (t[0] + ' ' + t[1]).toLowerCase().indexOf(q) < 0) continue;
      out.push('<div class="row' + (i === S.index ? ' cur' : '') + '" data-i="' + i + '"><div class="n">' + esc(t[0]) +
        '</div><div class="a">' + esc(t[1] || 'Unknown artist') + '</div><div class="d">' + fmt(t[2]) + '</div></div>');
      shown++;
    }
    if (!out.length) {
      out.push('<div class="empty">' + (tracks.length ? 'NO MATCHES' :
        'NO MUSIC FOUND<br>TAP WIFI TO SEND SONGS<br>OR COPY THEM TO /var/mobile/Documents/Music') + '</div>');
    } else if (shown >= MAX_ROWS) {
      out.push('<div class="empty">SHOWING FIRST ' + MAX_ROWS + ' &mdash; SEARCH TO NARROW</div>');
    }
    $('list').innerHTML = out.join('');
  }
  function markCurrent() {
    var rows = $('list').getElementsByClassName('row'), i;
    for (i = 0; i < rows.length; i++) {
      var on = Number(rows[i].getAttribute('data-i')) === S.index;
      rows[i].className = 'row' + (on ? ' cur' : '');
    }
  }

  var listTouchY = null, listMoved = false;
  $('list').addEventListener('touchstart', function (e) { listTouchY = e.touches[0].clientY; listMoved = false; }, false);
  $('list').addEventListener('touchmove', function (e) {
    if (listTouchY !== null && Math.abs(e.touches[0].clientY - listTouchY) > 8) listMoved = true;
  }, false);
  $('list').addEventListener('click', function (e) {
    if (listMoved) return;
    var el = e.target;
    while (el && el !== $('list') && !(el.className && String(el.className).indexOf('row') === 0)) el = el.parentNode;
    if (!el || el === $('list')) return;
    var i = Number(el.getAttribute('data-i'));
    if (isNaN(i)) return;
    post('playIndex', i);
    closeDrawer();
  }, false);

  function openDrawer() { renderList(); $('drawer').className = 'open'; }
  function closeDrawer() { $('search').blur(); $('drawer').className = ''; }
  tap('btnTracks', openDrawer);
  tap('btnClose', closeDrawer);
  var searchTimer = null;
  $('search').addEventListener('input', function () {
    clearTimeout(searchTimer);
    searchTimer = setTimeout(renderList, 120);
  }, false);

  // swipe the header down to close
  var dy0 = null;
  $('drawerHead').addEventListener('touchstart', function (e) { dy0 = e.touches[0].clientY; }, false);
  $('drawerHead').addEventListener('touchend', function (e) {
    if (dy0 !== null && e.changedTouches[0].clientY - dy0 > 50) closeDrawer();
    dy0 = null;
  }, false);

  /* ---------- Wi-Fi upload overlay ---------- */
  function renderServer() {
    $('btnSrvToggle').textContent = server.on ? 'STOP' : 'START';
    $('btnServer').className = 'ctl sm' + (server.on ? ' on' : '');
    if (server.on) {
      $('srvHint').textContent = server.url ? 'Open this address in a browser on the same Wi-Fi, then enter the PIN.' :
        'Server is on but no Wi-Fi address was found. Connect to Wi-Fi.';
      $('srvUrl').textContent = server.url || '';
      $('srvPin').textContent = server.pin || '';
    } else {
      $('srvHint').textContent = 'Send music from a computer on the same Wi-Fi.';
      $('srvUrl').textContent = '';
      $('srvPin').textContent = '';
    }
  }
  tap('btnServer', function () { $('serverBox').className = 'open'; });
  tap('btnSrvClose', function () { $('serverBox').className = ''; });
  tap('btnSrvToggle', function () { post(server.on ? 'serverOff' : 'serverOn'); });

  /* ---------- orb visualizer ---------- */
  var cv = $('orb'), ctx = cv.getContext('2d');
  var W = 300, H = 300, CX = 150, CY = 150, TICKS = 72;
  var smooth = 0, rot = 0, lastFrame = 0;
  var artImg = null, artReady = false;
  var peaks = [];
  var i0;
  for (i0 = 0; i0 < TICKS; i0++) peaks.push(0);

  function loadArt(url) {
    artReady = false; artImg = null;
    if (!url) return;
    var im = new Image();
    im.onload = function () { artImg = im; artReady = true; };
    im.src = url;
  }

  function draw(now) {
    requestAnimationFrame(draw);
    if (now - lastFrame < 33) return;       // ~30 fps is plenty on an iPhone 5
    var dt = Math.min(0.1, (now - lastFrame) / 1000 || 0.033);
    lastFrame = now;

    var target = S.playing ? S.level : 0;
    smooth += (target - smooth) * (target > smooth ? 0.45 : 0.12);
    rot += dt * (0.15 + smooth * 0.9);

    ctx.clearRect(0, 0, W, H);

    // glow
    var g = ctx.createRadialGradient(CX, CY, 40, CX, CY, 150);
    g.addColorStop(0, 'rgba(255,140,59,' + (0.10 + smooth * 0.25) + ')');
    g.addColorStop(1, 'rgba(255,140,59,0)');
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, W, H);

    // radial ticks
    var inner = 92, k, a, len, x1, y1, x2, y2, wob;
    ctx.lineCap = 'round';
    for (k = 0; k < TICKS; k++) {
      a = (k / TICKS) * Math.PI * 2 + rot;
      wob = 0.55 + 0.45 * Math.sin(k * 1.7 + rot * 7) * Math.sin(k * 0.45 - rot * 3);
      len = 4 + smooth * 40 * Math.abs(wob);
      peaks[k] = Math.max(len, peaks[k] - 60 * dt);
      x1 = CX + Math.cos(a) * inner; y1 = CY + Math.sin(a) * inner;
      x2 = CX + Math.cos(a) * (inner + len); y2 = CY + Math.sin(a) * (inner + len);
      ctx.strokeStyle = 'rgba(255,140,59,' + (0.35 + smooth * 0.6) + ')';
      ctx.lineWidth = 2.2;
      ctx.beginPath(); ctx.moveTo(x1, y1); ctx.lineTo(x2, y2); ctx.stroke();
      // cyan peak caps
      var pr = inner + peaks[k] + 3;
      ctx.fillStyle = 'rgba(92,225,255,' + (0.25 + smooth * 0.5) + ')';
      ctx.fillRect(CX + Math.cos(a) * pr - 1, CY + Math.sin(a) * pr - 1, 2, 2);
    }

    // rings
    ctx.lineWidth = 1;
    ctx.strokeStyle = 'rgba(255,204,111,' + (0.35 + smooth * 0.4) + ')';
    ctx.beginPath(); ctx.arc(CX, CY, inner - 6, 0, Math.PI * 2); ctx.stroke();
    ctx.strokeStyle = 'rgba(92,225,255,0.22)';
    ctx.beginPath(); ctx.arc(CX, CY, inner - 14 - smooth * 6, 0, Math.PI * 2); ctx.stroke();

    // centre disc: artwork or logo ring
    var r = 72 + smooth * 4;
    ctx.save();
    ctx.beginPath(); ctx.arc(CX, CY, r, 0, Math.PI * 2); ctx.closePath(); ctx.clip();
    if (artReady && artImg) {
      ctx.drawImage(artImg, CX - r, CY - r, r * 2, r * 2);
      ctx.fillStyle = 'rgba(2,6,15,0.18)'; ctx.fillRect(CX - r, CY - r, r * 2, r * 2);
    } else {
      // the Jarvis orb (same as the newer iPhone app): glowing core, three tilted rings, orbiting dots, a spinning line
      var t = now / 1000, r0 = 32, AM = '255,184,51';
      var spd = 0.45 + smooth * 1.6, sc = 1 + 0.04 * Math.sin(t * 1.2) + smooth * 0.1, q, rr, ang, tilt, dir, dp, dd;
      ctx.fillStyle = 'rgba(6,14,30,0.96)'; ctx.fillRect(CX - r, CY - r, r * 2, r * 2);
      ctx.save(); ctx.translate(CX, CY);
      var gl = ctx.createRadialGradient(0, 0, 0, 0, 0, r0 * 2.2);
      gl.addColorStop(0, 'rgba(' + AM + ',.55)'); gl.addColorStop(1, 'rgba(' + AM + ',0)');
      ctx.fillStyle = gl; ctx.fillRect(-r0 * 2.2, -r0 * 2.2, r0 * 4.4, r0 * 4.4);
      for (q = 0; q < 3; q++) {
        dir = (q % 2 === 0) ? 1 : -1; ang = t * spd * dir * (0.6 + 0.25 * q) + q * 1.05; tilt = 0.28 + 0.22 * q; rr = r0 * (1.15 + 0.22 * q) * sc;
        ctx.save(); ctx.rotate(ang); ctx.beginPath(); ctx.ellipse(0, 0, rr, rr * tilt, 0, 0, Math.PI * 2);
        ctx.strokeStyle = 'rgba(' + AM + ',' + (0.85 - 0.18 * q) + ')'; ctx.lineWidth = 2.2 - 0.4 * q; ctx.stroke(); ctx.restore();
      }
      for (q = 0; q < 28; q++) {
        ang = q / 28 * Math.PI * 2 - t * spd * 0.8; rr = r0 * 1.95 * sc; dp = 0.5 + 0.5 * Math.sin(ang); dd = 1 + 1.7 * dp;
        ctx.fillStyle = 'rgba(' + AM + ',' + (0.25 + 0.6 * dp) + ')';
        ctx.beginPath(); ctx.arc(Math.cos(ang) * rr, Math.sin(ang) * rr * 0.42, dd, 0, Math.PI * 2); ctx.fill();
      }
      var cr = r0 * 0.62 * sc, cg = ctx.createRadialGradient(0, 0, 0, 0, 0, cr);
      cg.addColorStop(0, 'rgba(255,255,255,.95)'); cg.addColorStop(0.5, 'rgb(' + AM + ')'); cg.addColorStop(1, 'rgba(' + AM + ',.2)');
      ctx.fillStyle = cg; ctx.beginPath(); ctx.arc(0, 0, cr, 0, Math.PI * 2); ctx.fill();
      ctx.rotate(t * spd * 1.4); ctx.strokeStyle = 'rgba(255,255,255,.7)'; ctx.lineWidth = 1.5;
      ctx.beginPath(); ctx.moveTo(-cr * 1.1, 0); ctx.lineTo(cr * 1.1, 0); ctx.stroke();
      ctx.restore();
    }
    ctx.restore();
    ctx.lineWidth = 2;
    ctx.strokeStyle = 'rgba(255,140,59,0.9)';
    ctx.beginPath(); ctx.arc(CX, CY, r, 0, Math.PI * 2); ctx.stroke();
  }
  requestAnimationFrame(draw);

  renderControls();
  renderServer();
  post('ready');
})();

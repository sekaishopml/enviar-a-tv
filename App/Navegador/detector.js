// Corre dentro de cada página y de cada marco, en un mundo aparte: la página no puede verlo ni cambiarlo.
(function () {
  'use strict';
  const seen = new Set();
  let measured = '';
  let touched = false;

  function tell(message) { window.webkit.messageHandlers.video.postMessage(message); }

  function report(address, certain) {
    let url;
    try { url = new URL(address, location.href).href; } catch (e) { return; }
    if (!/^https?:/.test(url) || seen.has(url)) return;
    if (!certain && !/\.(m3u8|mpd|mp4|m4v|webm|mkv|mov)$/i.test(new URL(url).pathname)) return;
    seen.add(url);
    tell({ kind: 'video', url: url, certain: certain });
  }

  try {
    new PerformanceObserver(function (list) {
      list.getEntries().forEach(function (entry) { report(entry.name, false); });
    }).observe({ type: 'resource', buffered: true });
  } catch (e) { /* queda la revisión de las etiquetas de video */ }

  let hadPlayer = false;
  function scan() {
    const videos = document.querySelectorAll('video');
    if (videos.length && !hadPlayer) { hadPlayer = true; tell({ kind: 'player' }); }
    document.querySelectorAll('video, video source').forEach(function (el) {
      if (el.currentSrc) report(el.currentSrc, true);
      if (el.src) report(el.src, true);
      if (!el.videoWidth || !/^https?:/.test(el.currentSrc)) return;
      const key = el.currentSrc + el.videoWidth + el.duration;
      if (key === measured) return;
      measured = key;
      tell({ kind: 'size', url: el.currentSrc, width: el.videoWidth, height: el.videoHeight, seconds: isFinite(el.duration) ? el.duration : 0 });
    });
  }

  document.addEventListener('touchend', function () { touched = true; }, true);
  document.addEventListener('loadedmetadata', scan, true);
  document.addEventListener('play', function () {
    scan();
    // Los videos que arrancan solos no abren el panel.
    if (touched) tell({ kind: 'play' });
  }, true);
  setInterval(scan, 1500);
})();

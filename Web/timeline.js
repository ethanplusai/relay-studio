// Keep a musical time under the pointer as the timeline changes scale.
let browseTimeline = false,
  settleZoom;
function defaultZoom(s) {
  return clamp(s.bars / 16, 1, 32);
}
function zoomReadout() {
  $('zoom').value = Math.log2(zoom);
  $('zoom').setAttribute('aria-valuetext', Math.round(zoom * 100) + '%');
  $('fitSong').textContent =
    zoom === 1 ? 'Fit' : 'Fit · ' + Math.round(zoom * 100) + '%';
}
function timelineZoom(value, clientX) {
  const b = $('board'),
    lanes = $('lanes');
  if (!lanes || view !== 'arrange') return;
  const rail = $('corner').offsetWidth,
    w = b.clientWidth - rail;
  if (w <= 0) return;
  const pos =
    (head / (song.bars * 4)) * (lanes.offsetWidth - rail) - b.scrollLeft;
  const x =
    clientX === undefined
      ? pos >= 0 && pos < w
        ? pos
        : w / 2
      : clamp(clientX - b.getBoundingClientRect().left - rail, 0, w);
  const fraction = (b.scrollLeft + x) / (lanes.offsetWidth - rail);
  zoom = clamp(value, 1, 32);
  const width = w * zoom,
    bar = width / song.bars;
  lanes.style.width = width + rail + 'px';
  lanes.style.setProperty('--bar', bar + 'px');
  b.scrollLeft = fraction * width - x;
  browseTimeline = zoom > 1;
  zoomReadout();
  position();
  // Reuse waveform canvases during the gesture. Redraw once at final resolution.
  clearTimeout(settleZoom);
  settleZoom = setTimeout(commitZoom, 140);
}
function commitZoom() {
  if (!settleZoom) return;
  clearTimeout(settleZoom);
  settleZoom = null;
  if ($('lanes')) board();
}
function pinchTimeline(x, y, delta) {
  const el = document.elementFromPoint(x, y);
  if (!el?.closest('#board') || !$('lanes') || $('modal').open) return;
  timelineZoom(zoom * Math.exp(delta * 1.8), x);
}
function setupTimeline() {
  const b = $('board');
  on('zoomout', () => timelineZoom(zoom / 1.5));
  on('zoomin', () => timelineZoom(zoom * 1.5));
  on('fitSong', () => timelineZoom(1));
  $('zoom').oninput = (e) => timelineZoom(2 ** Number(e.target.value));
  b.addEventListener(
    'wheel',
    (e) => {
      if (!$('lanes') || view !== 'arrange') return;
      const unit =
        e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? b.clientWidth : 1;
      if (e.ctrlKey || e.metaKey || e.altKey) {
        e.preventDefault();
        timelineZoom(
          zoom * Math.exp(-clamp(e.deltaY * unit, -150, 150) * 0.005),
          e.clientX,
        );
      } else if (e.shiftKey && !e.deltaX) {
        e.preventDefault();
        browseTimeline = true;
        b.scrollLeft += e.deltaY * unit;
      } else if (e.deltaX) {
        // Keep native momentum and diagonal scrolling, including horizontal mouse wheels.
        browseTimeline = true;
      }
    },
    { passive: false },
  );
}

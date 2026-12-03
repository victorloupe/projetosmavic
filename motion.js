/* ══════════════════════════════════════════
   MAVIC — Coreografia de entrada e contadores
   Anima apenas o que aparece na primeira pintura da página (janela de ~1,6s).
   Re-renderizações posteriores (filtros, drag-and-drop, sync) NÃO re-animam.
   Respeita prefers-reduced-motion e nunca deixa nada invisível se falhar.
   ══════════════════════════════════════════ */
(function () {
  'use strict';
  if (window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;

  var WINDOW_MS = 1600;
  var MAX_STAGGER = 12;

  // Grupos animados em sequência: cada grupo tem sua própria contagem de atraso
  var GROUPS = [
    { sel: '.page-title', base: 0 },
    { sel: '.dash-card, .pay-kpi-card, .serv-kpi-card', base: 1 },
    { sel: '.kcol, .kcol-mini, .dash-section-box, .cli-section-box', base: 2 },
    { sel: '.kcard', base: 4 },
  ];
  var COUNT_SEL = '.dc-val, .pay-kpi-card [class*="val"], .serv-kpi-card [class*="val"]';

  var RISE_MS = 700, STEP_MS = 55;
  var seen = new WeakSet();
  var counters = GROUPS.map(function () { return 0; });
  // Quando a página re-renderiza no meio da entrada (ex.: os dados da nuvem
  // chegam logo depois do cache local), os elementos novos continuam a
  // animação do ponto em que estavam, em vez de começar de novo (2ª piscada).
  var groupStart = GROUPS.map(function () { return null; });
  var countStart = null;

  // Instante real em que o navegador começou a 1ª animação de cada grupo
  // (linha do tempo do documento). Usado para alinhar quem entra depois.
  var realStart = {};
  function now() { return (document.timeline && document.timeline.currentTime) || performance.now(); }
  function captureStart(key, el) {
    if (realStart[key] != null || !el.getAnimations) return;
    requestAnimationFrame(function () {
      var a = el.getAnimations()[0];
      if (a && a.startTime != null && realStart[key] == null) realStart[key] = a.startTime;
    });
  }
  function elapsedSince(key, fallback) {
    return realStart[key] != null ? now() - realStart[key] : now() - fallback;
  }
  var start = performance.now();
  var observer;

  function rise(el, gi) {
    if (seen.has(el)) return;
    seen.add(el);
    var i = Math.min(counters[gi]++, MAX_STAGGER) + GROUPS[gi].base;
    var first = groupStart[gi] === null;
    if (first) groupStart[gi] = now();
    var delay = i * STEP_MS - (first ? 0 : elapsedSince('g' + gi, groupStart[gi]));
    if (delay + RISE_MS <= 0) return; // a entrada desse grupo já terminou: aparece direto
    el.style.animationDelay = delay + 'ms';
    el.classList.add('mv-rise');
    if (first) captureStart('g' + gi, el);
    el.addEventListener('animationend', function done() {
      el.classList.remove('mv-rise');
      el.style.animationDelay = '';
      el.removeEventListener('animationend', done);
    });
  }

  // ── Contador numérico (BRL, inteiros) ──
  var brl = new Intl.NumberFormat('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  function countUp(el) {
    if (seen.has(el)) return;
    seen.add(el);
    var txt = (el.textContent || '').trim();
    var m = txt.match(/^(R\$\s?)?(-?[\d.]+(?:,\d{2})?)$/);
    if (!m) return;
    var isMoney = !!m[1];
    var target = isMoney ? parseFloat(m[2].replace(/\./g, '').replace(',', '.')) : parseInt(m[2].replace(/\./g, ''), 10);
    if (!isFinite(target) || target === 0) return;
    var prefix = m[1] || '';
    if (countStart === null) countStart = performance.now();
    var dur = 900, t0 = countStart, last = null;
    if (performance.now() - t0 >= dur) return; // re-render depois da contagem: valor final direto
    function fmt(v) { return isMoney ? prefix + brl.format(v) : String(Math.round(v)); }
    function frame(now) {
      // Se o app re-renderizou o valor no meio da contagem, desiste e respeita o novo valor
      if (last !== null && el.textContent !== last) return;
      var p = Math.min(1, (now - t0) / dur);
      var e = 1 - Math.pow(1 - p, 3);
      last = p < 1 ? fmt(target * e) : txt;
      el.textContent = last;
      if (p < 1) requestAnimationFrame(frame);
    }
    requestAnimationFrame(frame);
  }

  // Barra do Faturamento: cresce uma vez; se for re-renderizada no meio,
  // continua do mesmo ponto em vez de voltar do zero.
  var GROW_SEL = '.dc-hero-fill', GROW_DELAY = 250, GROW_MS = 1100, growStart = null;
  function grow(el) {
    if (seen.has(el)) return;
    seen.add(el);
    var first = growStart === null;
    if (first) growStart = now();
    var delay = GROW_DELAY - (first ? 0 : elapsedSince('grow', growStart));
    if (delay + GROW_MS <= 0) return;
    el.style.animationDelay = delay + 'ms';
    el.classList.add('mv-grow');
    if (first) captureStart('grow', el);
  }

  function resetBatch() { counters = GROUPS.map(function () { return 0; }); }

  function scan(root) {
    if (!root || root.nodeType !== 1) return;
    GROUPS.forEach(function (g, gi) {
      if (root.matches && root.matches(g.sel)) rise(root, gi);
      root.querySelectorAll(g.sel).forEach(function (el) { rise(el, gi); });
    });
    if (root.matches && root.matches(GROW_SEL)) grow(root);
    root.querySelectorAll(GROW_SEL).forEach(grow);
    if (root.matches && root.matches(COUNT_SEL)) countUp(root);
    root.querySelectorAll(COUNT_SEL).forEach(countUp);
  }

  function stop() { if (observer) { observer.disconnect(); observer = null; } }

  function init() {
    scan(document.body);
    observer = new MutationObserver(function (muts) {
      if (performance.now() - start > WINDOW_MS) return stop();
      resetBatch();
      muts.forEach(function (m) { m.addedNodes.forEach(scan); });
    });
    observer.observe(document.body, { childList: true, subtree: true });
    setTimeout(stop, WINDOW_MS);
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();

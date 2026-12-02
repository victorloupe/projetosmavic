/* MAVIC — carrega o vídeo do login só quando faz sentido e faz fade-in ao ficar pronto.
   Sem rede, dados móveis econômicos ou redução de movimento: fica o traço animado. */
(function () {
  'use strict';
  var v = document.querySelector('.login-media-video');
  if (!v) return;
  var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  var conn = navigator.connection || {};
  if (reduce || conn.saveData || /(^|-)2g$/.test(conn.effectiveType || '')) return;

  v.addEventListener('loadeddata', function () {
    v.classList.add('is-ready');
    var p = v.play();
    if (p && p.catch) p.catch(function () {});
  }, { once: true });
  v.addEventListener('error', function () { v.remove(); }, { once: true });

  v.src = v.getAttribute('data-src');
  v.load();
})();

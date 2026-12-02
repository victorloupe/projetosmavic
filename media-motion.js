/* MAVIC — vídeos de fundo (login e portal): carregam só quando faz sentido e
   entram com fade-in ao ficar prontos. Sem rede, economia de dados ou redução
   de movimento: fica o fundo em traço/gradiente. Uso: <video data-src="...">. */
(function () {
  'use strict';
  var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  var conn = navigator.connection || {};
  if (reduce || conn.saveData || /(^|-)2g$/.test(conn.effectiveType || '')) return;

  document.querySelectorAll('video[data-src]').forEach(function (v) {
    v.addEventListener('loadeddata', function () {
      v.classList.add('is-ready');
      var p = v.play();
      if (p && p.catch) p.catch(function () {});
    }, { once: true });
    v.addEventListener('error', function () { v.remove(); }, { once: true });
    v.src = v.getAttribute('data-src');
    v.load();
  });
})();

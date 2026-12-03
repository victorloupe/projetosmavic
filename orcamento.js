// ══════════════════════════════════════════
//  ORÇAMENTO LOGIC
// ══════════════════════════════════════════
let editingOrcItemId = null;
let tempOrcAttachments = [];
let tempOrcShowAttachments = false; // controla se a seção de anexos entra no PDF/impressão (padrão: desligado)
let orcDefaultFilterApplied = false; // garante que o filtro padrão "Pendentes" só é aplicado uma vez, na primeira carga

function initPage() {
  ensureOrcNumbers();
  updateClientFilter();
  updateYearFilter();

  // Ao abrir a página pela primeira vez, começa filtrando por "Pendentes" em vez de "Todos".
  // Só roda uma única vez — chamadas seguintes de initPage() (ex.: depois de restaurar backup
  // ou editar tipos de projeto) preservam o filtro que o usuário já tiver escolhido na tela.
  if (!orcDefaultFilterApplied) {
    orcDefaultFilterApplied = true;
    const statusSel = document.getElementById('fOrcStatus');
    if (statusSel) statusSel.value = 'Pendente';
  }

  renderOrcamentos();
  setupOrcDropzoneEvents();
}

// Numeração sequencial (#1, #2, #3...) em vez do id interno (timestamp)
function getNextOrcNumber() {
  return Math.max(0, ...budgets.map(b => b.number || 0)) + 1;
}

// Preenche o número sequencial de orçamentos antigos que ainda não têm (compatibilidade)
function ensureOrcNumbers() {
  const missing = budgets.filter(b => !b.number).sort((a, b) => a.id - b.id);
  if (!missing.length) return;
  let next = getNextOrcNumber();
  missing.forEach(b => { b.number = next++; });
  scheduleSync();
}

// ══════════════════════════════════════════
//  CLIENTE DO ORÇAMENTO (select compartilhado)
// ══════════════════════════════════════════
// Campo de cliente virou um autocomplete: digitando, sugere clientes já
// cadastrados; se o nome não bater com nenhum, cria um cliente novo na hora
// (ensureOrcClient), tanto pra usar um já existente quanto pra criar um novo.
function populateOrcClientSelect(clientName) {
  const inp = document.getElementById('orcClient');
  if (!inp) return;
  inp.value = clientName || '';
}

function handleOrcClientInput() {
  const val = document.getElementById('orcClient').value.trim().toLowerCase();
  const box = document.getElementById('orcClientSuggest');
  if (!box) return;
  if (!val) return hideOrcClientSuggestions();
  const matches = clients.filter(c => c.name.toLowerCase().includes(val)).slice(0, 6);
  if (!matches.length) return hideOrcClientSuggestions();
  box.innerHTML = matches.map(c => `
    <div class="ac-item" onclick="selectOrcClientSuggestion(${c.id})">
      <div class="ac-item-top"><span class="ac-item-name">${c.name}</span></div>
    </div>
  `).join('');
  box.classList.remove('d-none');
}

function selectOrcClientSuggestion(clientId) {
  const cl = clients.find(c => c.id === clientId);
  if (!cl) return;
  document.getElementById('orcClient').value = cl.name;
  hideOrcClientSuggestions();
  handleOrcClientChange();
  updateOrcPreviewLabels();
}

function hideOrcClientSuggestions() {
  const box = document.getElementById('orcClientSuggest');
  if (box) { box.classList.add('d-none'); box.innerHTML = ''; }
}

function handleOrcClientBlur() {
  // Pequeno atraso pra deixar o clique numa sugestão acontecer antes de esconder.
  setTimeout(() => {
    hideOrcClientSuggestions();
    ensureOrcClient();
    updateOrcPreviewLabels();
  }, 150);
}

// Garante que o cliente digitado exista no CRM: usa o já cadastrado (match
// case-insensitive) ou cria um novo agora — permite orçar pra alguém que
// ainda não está no sistema, sem precisar ir na tela de Clientes primeiro.
function ensureOrcClient() {
  const inp = document.getElementById('orcClient');
  if (!inp) return null;
  const name = inp.value.trim();
  if (!name) return null;
  let cl = clients.find(c => c.name.toLowerCase() === name.toLowerCase());
  if (!cl) {
    cl = { id: Date.now(), name, products: [], token: genTokenStr() };
    clients.push(cl);
    scheduleSync();
    showToast(`Cliente "${name}" criado!`, 'success');
  } else if (inp.value !== cl.name) {
    inp.value = cl.name;
  }
  return cl;
}

// ══════════════════════════════════════════
//  MÁSCARA DE MOEDA (R$)
// MÁSCARA DE MOEDA BRL carregada globalmente de common.js

// Campos de escopo e condições (aparecem no PDF)
function setOrcTermsFields(src) {
  const t = src || {};
  const set = (id, v) => { const el = document.getElementById(id); if (el) el.value = v || ''; };
  set('orcDeadline', t.deadline);
  set('orcPayment', t.paymentTerms);
  set('orcScopeIn', t.scopeIn);
  set('orcScopeOut', t.scopeOut);
  const pix = document.getElementById('orcShowPix');
  if (pix) pix.checked = t.showPix !== false;
  const acc = document.getElementById('orcShowAccept');
  if (acc) acc.checked = t.showAccept === true;
  const portal = document.getElementById('orcShowInPortal');
  if (portal) portal.checked = t.showInPortal === true;
}

function getOrcTermsFields() {
  const val = (id) => (document.getElementById(id)?.value || '').trim();
  return {
    deadline: val('orcDeadline'),
    paymentTerms: val('orcPayment'),
    scopeIn: val('orcScopeIn'),
    scopeOut: val('orcScopeOut'),
    showPix: document.getElementById('orcShowPix') ? document.getElementById('orcShowPix').checked : true,
    showAccept: document.getElementById('orcShowAccept') ? document.getElementById('orcShowAccept').checked : false,
    showInPortal: document.getElementById('orcShowInPortal') ? document.getElementById('orcShowInPortal').checked : false
  };
}

// ── Aceite online (Portal do Cliente) ──
// Mesma regra da Edge Function cliente-data: o aceite vale para este conteúdo.
function budgetAcceptanceSnapshot(b) {
  const items = Array.isArray(b.items) ? b.items : [];
  return JSON.stringify({
    t: String(b.title || ''),
    i: items.map(x => [String(x.desc || ''), String(x.note || ''), Number(x.price || 0), parseInt(String(x.qty || 1)) || 1]),
    d: Number(b.discount || 0),
    dl: String(b.deadline || ''),
    pt: String(b.paymentTerms || ''),
    si: String(b.scopeIn || ''),
    so: String(b.scopeOut || ''),
    n: String(b.notes || '')
  });
}

// Aceite que ainda vale (o orçamento não mudou depois dele)
function getValidAcceptance(b) {
  const a = b && b.clientAcceptance;
  if (!a || !a.snapshot) return null;
  return a.snapshot === budgetAcceptanceSnapshot(b) ? a : null;
}

function fmtDateTimeBR(iso) {
  if (!iso) return '';
  const d = new Date(iso);
  return `${d.toLocaleDateString('pt-BR')} às ${d.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' })}`;
}

// Estado atual do formulário no formato do orçamento (para comparar com o aceite)
function getOrcFormBudgetDraft() {
  return {
    title: document.getElementById('orcTitle')?.value.trim() || '',
    items: tempOrcItems,
    discount: parseCurrencyInput(document.getElementById('orcDiscount')?.value || '0'),
    notes: document.getElementById('orcNotes')?.value.trim() || '',
    ...getOrcTermsFields()
  };
}

// Selo ao lado do título + faixa no topo do orçamento com a situação do aceite
function renderOrcAcceptIndicators() {
  const pill = document.getElementById('orcAcceptPill');
  const banner = document.getElementById('orcAcceptBanner');
  if (!pill || !banner) return;
  const id = parseInt(document.getElementById('orcId')?.value || '0');
  const b = id ? budgets.find(x => x.id === id) : null;
  const esc = (v) => escapeHtml(String(v || ''));
  const set = (cls, icon, text, bannerHtml) => {
    pill.hidden = false;
    pill.className = 'orc-accept-pill ' + cls;
    pill.innerHTML = `<i class="bi ${icon}"></i> ${text}`;
    banner.hidden = !bannerHtml;
    banner.className = 'no-print orc-accept-banner ' + cls;
    banner.innerHTML = bannerHtml || '';
  };
  const removeBtn = b ? `<button type="button" class="btn btn-ghost btn-sm" onclick="removeOrcAcceptance(${b.id})"><i class="bi bi-x-circle"></i> Remover aceite</button>` : '';
  const acc = b && b.clientAcceptance;

  if (acc) {
    const savedValid = acc.snapshot === budgetAcceptanceSnapshot(b);
    const draftValid = acc.snapshot === budgetAcceptanceSnapshot({ ...b, ...getOrcFormBudgetDraft() });
    const who = `<strong>${esc(acc.name)}</strong> em ${fmtDateTimeBR(acc.at)}`;
    if (savedValid && draftValid) {
      return set('is-ok', 'bi-patch-check-fill', 'Aceito pelo cliente',
        `<i class="bi bi-patch-check-fill"></i><div><strong>Este orçamento já foi aceito pelo cliente</strong><span>Aceito por ${who}. Se alterar itens, valores ou condições, o aceite deixa de valer.</span></div>${removeBtn}`);
    }
    if (savedValid && !draftValid) {
      return set('is-warn', 'bi-exclamation-triangle-fill', 'Alterando orçamento aceito',
        `<i class="bi bi-exclamation-triangle-fill"></i><div><strong>Você está alterando algo que o cliente já aceitou</strong><span>Aceito por ${who}. Se salvar assim, o cliente vai precisar aceitar de novo no portal. Para manter o aceite, feche sem salvar.</span></div>`);
    }
    return set('is-warn', 'bi-exclamation-triangle-fill', 'Aceite desatualizado',
      `<i class="bi bi-exclamation-triangle-fill"></i><div><strong>O cliente aceitou uma versão anterior</strong><span>Aceito por ${who}, mas o orçamento mudou depois. ${b.showInPortal ? 'Ele já pode aceitar a versão nova no portal.' : 'Ligue "Mostrar no portal" para ele aceitar a versão nova.'}</span></div>${removeBtn}`);
  }
  if (b && b.clientChangeRequest) {
    return set('is-warn', 'bi-chat-left-text-fill', 'Cliente pediu alteração',
      `<i class="bi bi-chat-left-text-fill"></i><div><strong>O cliente pediu alteração</strong><span>Em ${fmtDateTimeBR(b.clientChangeRequest.at)}: "${esc(b.clientChangeRequest.message)}"</span></div><button type="button" class="btn btn-ghost btn-sm" onclick="resolveOrcChangeRequest(${b.id})"><i class="bi bi-check2"></i> Resolvido</button>`);
  }
  if (document.getElementById('orcShowInPortal')?.checked && b) {
    return set('is-wait', 'bi-hourglass-split', 'Aguardando aceite no portal', '');
  }
  pill.hidden = true;
  banner.hidden = true;
}

// Tira o aceite do cliente (ex.: ele ligou avisando de um erro): o orçamento
// volta a ficar pendente no portal e ele pode aceitar de novo.
function removeOrcAcceptance(id) {
  const b = budgets.find(x => x.id === id);
  if (!b || !b.clientAcceptance) return;
  const acc = b.clientAcceptance;
  showConfirm(
    `Remover o aceite de <strong>${escapeHtml(acc.name || 'cliente')}</strong> (${fmtDateTimeBR(acc.at)})?<br><br>` +
    (b.showInPortal
      ? 'O orçamento volta a ficar pendente no portal e o cliente pode aceitar de novo.'
      : 'O orçamento volta a ficar pendente. Ligue "Mostrar no portal" para o cliente aceitar de novo.'),
    () => {
      const hist = Array.isArray(b.acceptanceHistory) ? b.acceptanceHistory : [];
      hist.push({ ...acc, removedAt: new Date().toISOString() });  // guarda o registro do aceite removido
      b.acceptanceHistory = hist;
      b.clientAcceptance = null;
      scheduleSync();
      renderOrcPortalStatus();
      renderOrcamentos();
      showToast('Aceite removido. O cliente pode aceitar de novo no portal.', 'success');
    },
    { title: 'Remover aceite do cliente', icon: 'bi bi-x-circle', okText: 'Remover aceite', danger: true }
  );
}

function renderOrcPortalStatus() {
  renderOrcAcceptIndicators();
  const box = document.getElementById('orcPortalStatus');
  if (!box) return;
  const id = parseInt(document.getElementById('orcId')?.value || '0');
  const b = id ? budgets.find(x => x.id === id) : null;
  const on = document.getElementById('orcShowInPortal')?.checked;
  const esc = (v) => escapeHtml(String(v || ''));
  let html = '';
  const acc = b && b.clientAcceptance;
  if (acc) {
    const stillValid = acc.snapshot === budgetAcceptanceSnapshot({ ...b, ...getOrcFormBudgetDraft() });
    html += stillValid
      ? `<div class="pt-portal-note is-ok"><i class="bi bi-patch-check-fill"></i><div><strong>Aceito pelo cliente</strong> em ${fmtDateTimeBR(acc.at)}, assinado como <strong>${esc(acc.name)}</strong> (${fmt(acc.total || 0)}).<br><button type="button" class="btn btn-ghost btn-sm" onclick="removeOrcAcceptance(${b.id})"><i class="bi bi-x-circle"></i> Remover aceite</button></div></div>`
      : `<div class="pt-portal-note is-warn"><i class="bi bi-exclamation-triangle-fill"></i><div><strong>O orçamento mudou depois do aceite</strong> de ${esc(acc.name)} (${fmtDateTimeBR(acc.at)}). Ao salvar, o cliente vai precisar aceitar de novo no portal.</div></div>`;
  }
  if (b && b.clientChangeRequest) {
    html += `<div class="pt-portal-note is-warn"><i class="bi bi-chat-left-text-fill"></i><div><strong>O cliente pediu alteração</strong> em ${fmtDateTimeBR(b.clientChangeRequest.at)}: "${esc(b.clientChangeRequest.message)}"<button type="button" class="btn btn-ghost btn-sm" onclick="resolveOrcChangeRequest(${b.id})">Marcar como resolvido</button></div></div>`;
  }
  const vu = document.getElementById('orcValidUntil')?.value || '';
  const expiredNow = vu && new Date(vu + 'T23:59:59') < new Date();
  if (on && expiredNow && !getValidAcceptance(b || {})) {
    html += `<div class="pt-portal-note is-warn"><i class="bi bi-hourglass-bottom"></i><div><strong>Orçamento vencido:</strong> ele não aparece mais no portal do cliente. Para liberar de novo, atualize a data de validade e salve.</div></div>`;
  } else if (on && !acc) {
    const cl = clients.find(c => (c.name || '').toLowerCase() === (document.getElementById('orcClient')?.value || '').trim().toLowerCase());
    html += `<div class="pt-portal-note"><i class="bi bi-send"></i><div>Depois de salvar, envie pelo WhatsApp: a mensagem já leva o link do portal${cl ? '' : ' (o cliente precisa estar cadastrado)'}.</div></div>`;
  }
  box.innerHTML = html;
}

function resolveOrcChangeRequest(id) {
  const b = budgets.find(x => x.id === id);
  if (!b) return;
  b.clientChangeRequest = null;
  scheduleSync();
  renderOrcPortalStatus();
  renderOrcamentos();
  showToast('Pedido de alteração marcado como resolvido', 'success');
}

function getOrcPortalLink(b) {
  const cl = clients.find(c => (c.name || '').toLowerCase().trim() === (b.client || '').toLowerCase().trim());
  if (!cl) return '';
  if (!cl.token) { cl.token = genTokenStr(); scheduleSync(); }
  try { return new URL(buildLink(cl.name, cl.token), location.href).href; } catch (e) { return buildLink(cl.name, cl.token); }
}

// Orçamento novo: reaproveita prazo, pagamento e escopo do último orçamento que tinha esses campos
function getLastOrcTermsDefaults() {
  const last = [...budgets].sort((a, b) => (b.id || 0) - (a.id || 0))
    .find(x => x.deadline || x.paymentTerms || x.scopeIn || x.scopeOut);
  if (!last) return {};
  return { deadline: last.deadline, paymentTerms: last.paymentTerms, scopeIn: last.scopeIn, scopeOut: last.scopeOut, showPix: last.showPix };
}

function orcLines(text) {
  return String(text || '').split(/\r?\n/).map(l => l.replace(/^[\s•\-–*]+/, '').trim()).filter(Boolean);
}

function formatOrcDoc(doc) {
  const digits = String(doc || '').replace(/\D/g, '');
  if (!digits) return '';
  const label = digits.length === 14 ? 'CNPJ' : digits.length === 11 ? 'CPF' : 'CPF/CNPJ';
  return `${label}: ${formatDocMask(doc)}`;
}

function renderOrcTermsPreview(b) {
  const box = document.getElementById('orcTermsPreview');
  if (!box) return;
  const t = b || getOrcTermsFields();
  const esc = (v) => escapeHtml(String(v || ''));
  const list = (arr) => `<ul>${arr.map(x => `<li>${esc(x)}</li>`).join('')}</ul>`;
  const inc = orcLines(t.scopeIn), exc = orcLines(t.scopeOut);
  let html = '';
  if (inc.length || exc.length) {
    html += `<div class="pt-block"><div class="proposal-section-lbl">ESCOPO</div><div class="pt-grid">
      ${inc.length ? `<div class="pt-scope pt-in"><div class="pt-sub">Incluso</div>${list(inc)}</div>` : ''}
      ${exc.length ? `<div class="pt-scope pt-out"><div class="pt-sub">Não incluso</div>${list(exc)}</div>` : ''}
    </div></div>`;
  }
  const pixKey = localStorage.getItem('mavic_pixKey') || '';
  const cells = [];
  if (t.deadline) cells.push(['Prazo de entrega', esc(t.deadline)]);
  if (t.paymentTerms) cells.push(['Forma de pagamento', esc(t.paymentTerms)]);
  if (t.showPix !== false && pixKey) cells.push(['Pix', `${esc(pixKey)}<small>${esc(localStorage.getItem('mavic_pixName') || '')}${localStorage.getItem('mavic_pixBank') ? ' · ' + esc(localStorage.getItem('mavic_pixBank')) : ''}</small>`]);
  if (cells.length) {
    html += `<div class="pt-block"><div class="proposal-section-lbl">CONDIÇÕES</div><div class="pt-cond">${cells.map(c => `<div><span>${c[0]}</span><strong>${c[1]}</strong></div>`).join('')}</div></div>`;
  }
  const acceptBlock = document.getElementById('orcAcceptBlock');
  if (acceptBlock) acceptBlock.classList.toggle('is-off', t.showAccept !== true);
  box.innerHTML = html;
  box.style.display = html ? '' : 'none';
}

function openOrcamentoModal(id = null) {
  if (!document.getElementById('orcClient')) return;

  editingOrcItemId = null;
  document.getElementById('newOrcItemDesc').value = '';
  document.getElementById('newOrcItemNote').value = '';
  document.getElementById('newOrcItemPrice').value = '';
  document.getElementById('newOrcItemQty').value = 1;
  document.getElementById('orcNotes').value = '';
  document.getElementById('orcDiscount').value = toBRLInputStr(0);
  populateOrcNotesTemplateSelect();
  populateProjectTypeSelects();
  hideOrcItemSuggestions();

  if (id) {
    const b = budgets.find(x => x.id === id);
    if (!b) return;
    if (!b.number) { b.number = getNextOrcNumber(); scheduleSync(); }
    document.getElementById('orcId').value = b.id;
    document.getElementById('orcNumber').value = b.number;
    populateOrcClientSelect(b.client);
    document.getElementById('orcTitle').value = b.title;
    document.getElementById('orcDate').value = b.date;
    document.getElementById('orcValidUntil').value = b.validUntil;
    document.getElementById('orcStatus').value = b.status;
    document.getElementById('orcProjectType').value = b.projectType || 'Residencial';
    document.getElementById('orcNotes').value = b.notes || '';
    document.getElementById('orcDiscount').value = toBRLInputStr(b.discount || 0);
    tempOrcItems = [...b.items];
    tempOrcAttachments = Array.isArray(b.attachments) ? JSON.parse(JSON.stringify(b.attachments)) : [];
    tempOrcShowAttachments = b.showAttachments === true;
    setOrcTermsFields(b);
    document.getElementById('orcModalTitle').textContent = b.status === 'Convertido' ? `Pedido #${b.number || b.id}` : `Editar Orçamento #${b.number || b.id}`;
    document.getElementById('btnPrnOrc').style.display = 'inline-flex';
    document.getElementById('btnPdfOrc').style.display = 'inline-flex';
    document.getElementById('btnDownloadPdfOrc').style.display = 'inline-flex';
    document.getElementById('btnSharePdfOrc').style.display = 'inline-flex';
    const btnFatModal = document.getElementById('btnOrcModalFaturar');
    if (btnFatModal) btnFatModal.style.display = b.status === 'Convertido' ? 'none' : 'inline-flex';

    handleOrcClientChange(true);
  } else {
    document.getElementById('orcId').value = '';
    document.getElementById('orcNumber').value = getNextOrcNumber();
    populateOrcClientSelect('');
    document.getElementById('orcTitle').value = '';
    document.getElementById('orcDate').value = today();
    
    const d = new Date();
    d.setDate(d.getDate() + 15);
    document.getElementById('orcValidUntil').value = d.toISOString().split('T')[0];
    document.getElementById('orcStatus').value = 'Pendente';
    document.getElementById('orcProjectType').value = 'Residencial';
    tempOrcItems = [];
    tempOrcAttachments = [];
    tempOrcShowAttachments = false;
    setOrcTermsFields(getLastOrcTermsDefaults());
    document.getElementById('orcModalTitle').textContent = 'Novo Orçamento';
    document.getElementById('btnPrnOrc').style.display = 'none';
    document.getElementById('btnPdfOrc').style.display = 'none';
    document.getElementById('btnDownloadPdfOrc').style.display = 'none';
    document.getElementById('btnSharePdfOrc').style.display = 'none';
    const btnFatModal = document.getElementById('btnOrcModalFaturar');
    if (btnFatModal) btnFatModal.style.display = 'none';
  }
  
  // Renderizar seção de Histórico de Faturamento e Projetos Vinculados
  const histSec = document.getElementById('orcHistorySection');
  const histList = document.getElementById('orcHistoryList');
  if (histSec && histList) {
    if (id) {
      const bObj = budgets.find(x => x.id === id);
      if (bObj && Array.isArray(bObj.history) && bObj.history.length) {
        histSec.style.display = 'block';
        histList.innerHTML = bObj.history.map(h => `
          <div class="orc-history-item">
            <div>
              <div style="font-weight:600;color:var(--text);display:flex;align-items:center;gap:6px">
                <i class="bi bi-check-circle" style="color:var(--green)"></i>
                <span>Projeto criado: <strong>${escapeHtml(h.projectName || 'Projeto')}</strong></span>
              </div>
              <div style="font-size:11px;color:var(--text3);margin-top:2px">
                ${h.date ? new Date(h.date + 'T12:00:00').toLocaleDateString('pt-BR') : ''} ${h.time ? 'às ' + h.time : ''} · ${(h.items || []).join(', ')}
              </div>
            </div>
            <div style="text-align:right">
              <span style="font-weight:700;font-family:'Outfit',sans-serif;color:var(--accent);font-size:13px">${fmt(h.value)}</span>
            </div>
          </div>
        `).join('');
      } else {
        histSec.style.display = 'none';
        histList.innerHTML = '';
      }
    } else {
      histSec.style.display = 'none';
      histList.innerHTML = '';
    }
  }

  updateOrcItemFormMode();
  renderOrcItems();
  renderOrcAttachments();
  updateOrcPreviewLabels();
  document.getElementById('orcamentoOverlay').classList.add('open');
}

function closeOrcamentoModal() {
  document.getElementById('orcamentoOverlay').classList.remove('open');
}

function handleOrcClientChange(keepTitle = false) {
  const clientName = document.getElementById('orcClient').value;
  if (clientName && !document.getElementById('orcTitle').value && !keepTitle) {
    document.getElementById('orcTitle').value = `Proposta Comercial - ${clientName}`;
  }
  hideOrcItemSuggestions();
}

// ══════════════════════════════════════════
//  AUTOCOMPLETE — tabela de preços do cliente
// ══════════════════════════════════════════
function handleOrcItemDescInput() {
  const val = document.getElementById('newOrcItemDesc').value.trim().toLowerCase();
  const box = document.getElementById('orcItemSuggest');
  if (!box) return;
  const clientName = document.getElementById('orcClient').value;
  const cl = clients.find(c => c.name === clientName);

  if (!val) return hideOrcItemSuggestions();

  // Busca serviços gerais e serviços associados a este cliente
  const availableServices = getServicesForClient(cl ? cl.id : null);
  const clientLegacyProducts = (cl && Array.isArray(cl.products)) ? cl.products : [];
  
  const allItems = [...availableServices];
  clientLegacyProducts.forEach(lp => {
    if (!allItems.some(x => (x.name || '').toLowerCase() === (lp.name || '').toLowerCase())) {
      allItems.push(lp);
    }
  });

  const matches = allItems.filter(p => (p.name || '').toLowerCase().includes(val)).slice(0, 6);
  if (!matches.length) return hideOrcItemSuggestions();

  box.innerHTML = matches.map(p => `
    <div class="ac-item" onclick="selectOrcItemSuggestion('${p.id}')">
      <div class="ac-item-top">
        <span class="ac-item-name">${escapeHtml(p.name)}</span>
        <span class="ac-item-price">${fmt(p.price || 0)}</span>
      </div>
      ${p.desc ? `<div class="ac-item-desc">${escapeHtml(p.desc)}</div>` : ''}
    </div>
  `).join('');
  box.classList.remove('d-none');
}

function selectOrcItemSuggestion(prodId) {
  const clientName = document.getElementById('orcClient').value;
  const cl = clients.find(c => c.name === clientName);
  
  const availableServices = getServicesForClient(cl ? cl.id : null);
  const clientLegacyProducts = (cl && Array.isArray(cl.products)) ? cl.products : [];
  const allItems = [...availableServices, ...clientLegacyProducts];

  const prod = allItems.find(p => String(p.id) === String(prodId));
  if (!prod) return;

  document.getElementById('newOrcItemDesc').value = prod.name;
  document.getElementById('newOrcItemPrice').value = toBRLInputStr(prod.price || 0);
  document.getElementById('newOrcItemNote').value = prod.desc || '';
  hideOrcItemSuggestions();
  document.getElementById('newOrcItemPrice').focus();
}

function hideOrcItemSuggestions() {
  const box = document.getElementById('orcItemSuggest');
  if (box) { box.classList.add('d-none'); box.innerHTML = ''; }
}

document.addEventListener('click', (e) => {
  if (!e.target.closest('#newOrcItemDesc') && !e.target.closest('#orcItemSuggest')) hideOrcItemSuggestions();
  if (!e.target.closest('#orcClient') && !e.target.closest('#orcClientSuggest')) hideOrcClientSuggestions();
});


function updateOrcPreviewLabels(budgetParam = null) {
  const orcIdVal = parseInt(document.getElementById('orcId')?.value || '0');
  const b = budgetParam || budgets.find(x => x.id === orcIdVal);
  const clientName = document.getElementById('orcClient')?.value.trim() || b?.client || '';
  const title = document.getElementById('orcTitle')?.value.trim() || b?.title || '';
  const date = document.getElementById('orcDate')?.value || b?.date || '';
  const validUntil = document.getElementById('orcValidUntil')?.value || b?.validUntil || '';
  const notes = document.getElementById('orcNotes')?.value.trim() || b?.notes || '';
  const number = document.getElementById('orcNumber')?.value || b?.number || '';
  const projectType = document.getElementById('orcProjectType')?.value || b?.projectType || '';
  const discountVal = parseCurrencyInput(document.getElementById('orcDiscount')?.value || String(b?.discount || 0));
  const status = document.getElementById('orcStatus')?.value || b?.status || '';
  const isConvertido = (status === 'Convertido' || b?.status === 'Convertido');
  
  const cl = clients.find(x => x.name.toLowerCase() === clientName.toLowerCase());
  
  // Projeto e Tipo de Projeto
  const projNameEl = document.getElementById('lblOrcProjectName');
  if (projNameEl) {
    projNameEl.textContent = title || (clientName ? `Projeto - ${clientName}` : (isConvertido ? 'Pedido de Projeto' : 'Proposta de Projeto'));
  }
  const projTypeEl = document.getElementById('lblOrcProjectTypePreview');
  if (projTypeEl) {
    projTypeEl.textContent = projectType || 'Geral';
  }

  // Cliente
  const clientNameEl = document.getElementById('lblOrcClientName');
  if (clientNameEl) {
    clientNameEl.textContent = clientName || '—';
  }
  
  let phoneStr = 'Não informado';
  if (cl && cl.phone) {
    phoneStr = formatPhone(cl.phone);
  }
  const clientPhoneEl = document.getElementById('lblOrcClientPhone');
  if (clientPhoneEl) {
    clientPhoneEl.textContent = phoneStr;
  }
  
  // Emissor MAVIC
  const companyName = localStorage.getItem('mavic_companyName') || 'MAVIC Arquitetura e Engenharia';
  const companyDoc = localStorage.getItem('mavic_companyDoc') || '35060501841';
  const companyEmail = localStorage.getItem('mavic_companyEmail') || 'projetos.mavic@hotmail.com';
  const companyInsta = localStorage.getItem('mavic_companyInsta') || '@mavic.arquitetuta';
  
  const hName = document.getElementById('lblOrcProviderHeaderName');
  const hContact = document.getElementById('lblOrcProviderHeaderContact');
  const hDoc = document.getElementById('lblOrcProviderHeaderDoc');
  if (hName) hName.textContent = companyName;
  if (hContact) hContact.textContent = `${companyEmail} | ${companyInsta}`;
  if (hDoc) hDoc.textContent = formatOrcDoc(companyDoc);
  
  // Identificação e Datas
  const numEl = document.getElementById('lblProposalNum');
  if (numEl) {
    numEl.textContent = isConvertido 
      ? (number ? `Pedido #${number}` : 'Pedido') 
      : (number ? `Orçamento #${number}` : 'Novo Orçamento');
  }
  
  const dateEl = document.getElementById('lblOrcDatePreview');
  if (dateEl) {
    dateEl.textContent = date ? new Date(date + 'T12:00:00').toLocaleDateString('pt-BR') : '—';
  }

  const validEl = document.getElementById('lblOrcValidUntilPreview');
  if (validEl) {
    validEl.textContent = validUntil ? new Date(validUntil + 'T12:00:00').toLocaleDateString('pt-BR') : '—';
  }
  
  const notesEl = document.getElementById('lblOrcNotesPreview');
  if (notesEl) {
    notesEl.textContent = notes || 'Nenhuma observação informada.';
  }
  
  // Calculate discount & totals
  const subtotal = tempOrcItems.reduce((s, x) => s + (parseFloat(x.price || 0) * parseInt(x.qty || 1)), 0);
  const totalGeral = Math.max(0, subtotal - discountVal);
  
  const subLabel = document.getElementById('lblOrcSubtotalPreview');
  const discLabel = document.getElementById('lblOrcDiscountPreview');
  const discRow = document.getElementById('lblOrcDiscountRow');
  const totalLabel = document.getElementById('lblOrcTotalGeralPreview');
  
  if (subLabel) subLabel.textContent = fmt(subtotal);
  if (discLabel) discLabel.textContent = fmt(discountVal);
  if (discRow) discRow.style.display = discountVal > 0 ? 'flex' : 'none';
  if (totalLabel) totalLabel.textContent = fmt(totalGeral);
  
  renderOrcTermsPreview();
  renderOrcPortalStatus();

  const sigName = document.getElementById('lblSigProviderName');
  if (sigName) {
    sigName.textContent = companyName.startsWith('MAVIC') ? 'Victor Lourenço Pereira' : companyName;
  }
}

// Preenche o <select> com as observações padrão salvas (config.noteTemplates),
// mais a opção fixa de limpar o campo.
function populateOrcNotesTemplateSelect() {
  const sel = document.getElementById('orcNotesTemplate');
  if (!sel) return;
  const list = noteTemplates && noteTemplates.length ? noteTemplates : (typeof INIT_NOTE_TEMPLATES !== 'undefined' ? INIT_NOTE_TEMPLATES : []);
  sel.innerHTML = '<option value="">Selecione uma observação padrão...</option>'
    + list.map(t => `<option value="${t.id}">${t.title}</option>`).join('')
    + '<option value="limpar">Limpar Observações</option>';
}

function applyOrcNotesTemplate() {
  const sel = document.getElementById('orcNotesTemplate');
  if (!sel) return;
  const tSel = sel.value;
  const area = document.getElementById('orcNotes');
  if (!area) return;

  const list = noteTemplates && noteTemplates.length ? noteTemplates : (typeof INIT_NOTE_TEMPLATES !== 'undefined' ? INIT_NOTE_TEMPLATES : []);

  if (tSel === 'limpar') {
    area.value = '';
  } else if (tSel) {
    const t = list.find(x => x.id === tSel);
    if (t) area.value = t.text;
  }

  updateOrcPreviewLabels();
}

// ══════════════════════════════════════════
//  GERENCIAR OBSERVAÇÕES PADRÃO
// ══════════════════════════════════════════
function openManageNotesModal() {
  const list = document.getElementById('notesManagerList');
  if (!list) return;
  list.innerHTML = noteTemplates.map(t => `
    <div class="nm-row" data-id="${t.id}" style="border:1px solid var(--border);border-radius:10px;padding:10px;display:flex;flex-direction:column;gap:6px">
      <div style="display:flex;gap:6px">
        <input class="inp inp-sm nm-title" value="${t.title.replace(/"/g,'&quot;')}" placeholder="Nome da observação" style="flex:1">
        <button class="btn btn-danger btn-sm" onclick="this.closest('.nm-row').remove()" title="Excluir"><i class="bi bi-trash3"></i></button>
      </div>
      <textarea class="inp nm-text" rows="4" placeholder="Texto da observação...">${t.text}</textarea>
    </div>
  `).join('') || '<p style="font-size:12.5px;color:var(--text3);text-align:center;padding:10px">Nenhuma observação padrão ainda.</p>';
  document.getElementById('notesOverlay').classList.add('open');
}
function closeManageNotesModal() {
  document.getElementById('notesOverlay').classList.remove('open');
}
function addNoteTemplateInput() {
  const list = document.getElementById('notesManagerList');
  const empty = list.querySelector('p');
  if (empty) empty.remove();
  const row = document.createElement('div');
  row.className = 'nm-row';
  row.dataset.id = '';
  row.style.cssText = 'border:1px solid var(--border);border-radius:10px;padding:10px;display:flex;flex-direction:column;gap:6px';
  row.innerHTML = `
    <div style="display:flex;gap:6px">
      <input class="inp inp-sm nm-title" placeholder="Nome da observação" style="flex:1">
      <button class="btn btn-danger btn-sm" onclick="this.closest('.nm-row').remove()" title="Excluir"><i class="bi bi-trash3"></i></button>
    </div>
    <textarea class="inp nm-text" rows="4" placeholder="Texto da observação..."></textarea>
  `;
  list.appendChild(row);
  row.querySelector('.nm-title').focus();
}
function saveNoteTemplates() {
  const rows = document.querySelectorAll('#notesManagerList .nm-row');
  const updated = [];
  rows.forEach(r => {
    const title = r.querySelector('.nm-title').value.trim();
    const text = r.querySelector('.nm-text').value.trim();
    if (!title) return;
    const id = r.dataset.id || ('t' + Date.now() + Math.floor(Math.random() * 1000));
    updated.push({ id, title, text });
  });
  noteTemplates = updated;
  scheduleSync();
  populateOrcNotesTemplateSelect();
  closeManageNotesModal();
  showToast('Observações padrão atualizadas!', 'success');
}

function addOrcItem() {
  const desc = document.getElementById('newOrcItemDesc').value.trim();
  const note = document.getElementById('newOrcItemNote').value.trim();
  const price = parseCurrencyInput(document.getElementById('newOrcItemPrice').value);
  const qty = parseInt(document.getElementById('newOrcItemQty').value) || 1;

  if (!desc) return showToast('Preencha o nome do produto/serviço', 'warning');
  if (isNaN(price) || price <= 0) return showToast('Informe um valor válido', 'warning');

  if (editingOrcItemId) {
    const item = tempOrcItems.find(i => i.id === editingOrcItemId);
    if (item) {
      item.desc = desc;
      item.note = note;
      item.price = price;
      item.qty = qty;
    }
    showToast('Item atualizado!', 'success');
    cancelOrcItemEdit();
  } else {
    tempOrcItems.push({ id: Date.now(), desc, note, price, qty });
    saveOrcItemToClientCatalog(desc, price, note);
    document.getElementById('newOrcItemDesc').value = '';
    document.getElementById('newOrcItemNote').value = '';
    document.getElementById('newOrcItemPrice').value = '';
    document.getElementById('newOrcItemQty').value = 1;
  }

  renderOrcItems();
}

// Salva o item na "Tabela de Preços" do cliente selecionado, se ele ainda não
// tiver um produto com esse nome — assim fica disponível pra sugestão em
// orçamentos futuros, igual pediu: usar um que já existe ou criar um novo.
function saveOrcItemToClientCatalog(name, price, desc) {
  const cl = ensureOrcClient();
  if (!cl) return;
  if (!cl.products) cl.products = [];
  const exists = cl.products.some(p => p.name.toLowerCase() === name.toLowerCase());
  if (!exists) {
    cl.products.push({ id: Date.now(), name, price, desc });
    scheduleSync();
  }
}

function editOrcItem(itemId) {
  const item = tempOrcItems.find(i => i.id === itemId);
  if (!item) return;
  editingOrcItemId = itemId;
  document.getElementById('newOrcItemDesc').value = item.desc;
  document.getElementById('newOrcItemNote').value = item.note || '';
  document.getElementById('newOrcItemPrice').value = toBRLInputStr(item.price);
  document.getElementById('newOrcItemQty').value = item.qty;
  updateOrcItemFormMode();
  renderOrcItems();
  document.getElementById('newOrcItemDesc').focus();
}

function cancelOrcItemEdit() {
  editingOrcItemId = null;
  document.getElementById('newOrcItemDesc').value = '';
  document.getElementById('newOrcItemNote').value = '';
  document.getElementById('newOrcItemPrice').value = '';
  document.getElementById('newOrcItemQty').value = 1;
  updateOrcItemFormMode();
  renderOrcItems();
}

function updateOrcItemFormMode() {
  const label = document.getElementById('orcItemFormLabel');
  const submitBtn = document.getElementById('btnOrcItemSubmit');
  const cancelBtn = document.getElementById('btnOrcItemCancel');
  if (!label || !submitBtn || !cancelBtn) return;
  if (editingOrcItemId) {
    label.innerHTML = '<i class="bi bi-pencil"></i> Editando Item';
    submitBtn.innerHTML = '<i class="bi bi-check2"></i>';
    submitBtn.title = 'Salvar alterações';
    cancelBtn.style.display = '';
  } else {
    label.textContent = 'Adicionar Item à Proposta';
    submitBtn.innerHTML = '+';
    submitBtn.title = 'Adicionar';
    cancelBtn.style.display = 'none';
  }
}

function removeOrcItem(itemId) {
  tempOrcItems = tempOrcItems.filter(item => item.id !== itemId);
  if (editingOrcItemId === itemId) cancelOrcItemEdit();
  renderOrcItems();
}

function renderItemDescription(item) {
  let title = item.desc;
  let sub = item.note || '';

  // Compatibilidade com itens antigos que embutiam a descrição no próprio nome
  if (!sub && title.includes(' - ')) {
    const idx = title.indexOf(' - ');
    sub = title.substring(idx + 3);
    title = title.substring(0, idx);
  } else if (!sub && title.includes('\n')) {
    const idx = title.indexOf('\n');
    sub = title.substring(idx + 1);
    title = title.substring(0, idx);
  }

  if (sub) {
    return `<div class="proposal-item-name">${title}</div><div class="proposal-item-desc">${sub}</div>`;
  }
  return `<div class="proposal-item-name">${title}</div>`;
}

function renderOrcItems() {
  const tbody = document.getElementById('orcItemsTableBody');
  const previewSubtotal = document.getElementById('lblOrcSubtotalPreview');
  const previewDiscount = document.getElementById('lblOrcDiscountPreview');
  const previewTotalGeral = document.getElementById('lblOrcTotalGeralPreview');
  const inputTotal = document.getElementById('orcTotalVal');
  const discountVal = parseCurrencyInput(document.getElementById('orcDiscount')?.value || '0');

  if (!tempOrcItems.length) {
    tbody.innerHTML = `<tr><td colspan="5" style="text-align:center;color:var(--text3);padding:24px">Nenhum produto ou serviço adicionado</td></tr>`;
    if (previewSubtotal) previewSubtotal.textContent = fmt(0);
    if (previewDiscount) previewDiscount.textContent = fmt(0);
    if (previewTotalGeral) previewTotalGeral.textContent = fmt(0);
    if (inputTotal) inputTotal.value = fmt(0);
    return;
  }

  let total = 0;
  let html = tempOrcItems.map((item) => {
    const qty = parseInt(item.qty || 1);
    const subtotal = parseFloat(item.price || 0) * qty;
    total += subtotal;

    const fmtVal = fmt(item.price);
    const fmtSub = fmt(subtotal);
    const isEditing = editingOrcItemId === item.id;

    return `
      <tr${isEditing ? ' class="orc-item-editing"' : ''}>
        <td>
          ${renderItemDescription(item)}
        </td>
        <td style="text-align:center;font-weight:600;color:var(--text2)">
          ${qty}
        </td>
        <td style="text-align:right;font-weight:600;font-family:'Outfit',sans-serif;color:var(--text2)">${fmtVal}</td>
        <td style="text-align:right;font-weight:700;font-family:'Outfit',sans-serif;color:var(--text)">${fmtSub}</td>
        <td style="text-align:center" class="no-print">
          <button class="prod-del" onclick="editOrcItem(${item.id})" title="Editar item"><i class="bi bi-pencil"></i></button>
          <button class="prod-del" onclick="removeOrcItem(${item.id})" title="Remover item"><i class="bi bi-trash3"></i></button>
        </td>
      </tr>
    `;
  }).join('');

  tbody.innerHTML = html;

  const totalGeral = Math.max(0, total - discountVal);

  if (previewSubtotal) previewSubtotal.textContent = fmt(total);
  if (previewDiscount) previewDiscount.textContent = fmt(discountVal);
  if (previewTotalGeral) previewTotalGeral.textContent = fmt(totalGeral);
  if (inputTotal) inputTotal.value = fmt(totalGeral);
}

function saveOrcamento() {
  const clientObj = ensureOrcClient();
  const client = clientObj ? clientObj.name : document.getElementById('orcClient').value.trim();
  const title = document.getElementById('orcTitle').value.trim();
  const date = document.getElementById('orcDate').value;
  const validUntil = document.getElementById('orcValidUntil').value;
  const status = document.getElementById('orcStatus').value;
  const projectType = document.getElementById('orcProjectType').value;
  const notes = document.getElementById('orcNotes').value.trim();
  const discount = parseCurrencyInput(document.getElementById('orcDiscount').value);

  if (!client || !title) return showToast('Cliente e Título são obrigatórios', 'warning');
  if (!tempOrcItems.length) return showToast('Adicione pelo menos um item ao orçamento', 'warning');

  const id = document.getElementById('orcId').value;
  const total = tempOrcItems.reduce((s, x) => s + (parseFloat(x.price || 0) * parseInt(x.qty || 1)), 0);

  const bData = {
    id: id ? parseInt(id) : Date.now(),
    number: parseInt(document.getElementById('orcNumber').value) || getNextOrcNumber(),
    client,
    title,
    date,
    validUntil,
    status,
    projectType,
    notes,
    items: tempOrcItems,
    attachments: tempOrcAttachments || [],
    showAttachments: tempOrcShowAttachments,
    discount,
    total,
    ...getOrcTermsFields()
  };

  if (id) {
    const idx = budgets.findIndex(x => x.id === parseInt(id));
    if (idx > -1) {
      bData.status = budgets[idx].status === 'Convertido' ? 'Convertido' : status;
      // Mantém campos que não estão no formulário (ex.: histórico de faturamento)
      const hadValidAcceptance = !!getValidAcceptance(budgets[idx]);
      budgets[idx] = { ...budgets[idx], ...bData };
      if (hadValidAcceptance && !getValidAcceptance(budgets[idx])) {
        setTimeout(() => showToast('O orçamento mudou depois do aceite: o cliente vai precisar aceitar de novo no portal.', 'warning'), 400);
      }
      const isConvertido = (bData.status === 'Convertido');
      showToast(isConvertido ? 'Pedido atualizado!' : 'Orçamento atualizado!', 'success');
    }
  } else {
    budgets.push(bData);
    showToast('Orçamento criado!', 'success');
  }
  
  if (bData.showInPortal) getOrcPortalLink(bData);  // garante o link (token) do cliente
  closeOrcamentoModal();
  scheduleSync();
  updateClientFilter();
  updateYearFilter();
  renderOrcamentos();
  return bData.id;
}

function saveOrcamentoAndDownloadPdf() {
  const savedId = saveOrcamento();
  if (savedId) downloadOrcamentoPDFDirect(savedId);
}

function saveOrcamentoAndFaturar() {
  const savedId = saveOrcamento();
  if (savedId) {
    transformBudgetToProject(savedId);
  }
}

function renderOrcKpis() {
  const kpiEl = document.getElementById('orcKpis');
  if (!kpiEl) return;

  const total = budgets.reduce((acc, b) => acc + (b.total - (parseFloat(b.discount) || 0)), 0);
  const pendentes = budgets.filter(b => b.status === 'Pendente' || b.status === 'Parcial');
  const pendenteTotal = pendentes.reduce((acc, b) => acc + (b.total - (parseFloat(b.discount) || 0)), 0);
  const convertidos = budgets.filter(b => b.status === 'Convertido' || b.status === 'Aprovado');
  const convertidoTotal = convertidos.reduce((acc, b) => acc + (b.total - (parseFloat(b.discount) || 0)), 0);
  const taxa = budgets.length ? Math.round((convertidos.length / budgets.length) * 100) : 0;
  const parcialCount = budgets.filter(b => b.status === 'Parcial').length;

  kpiEl.innerHTML = `
    <div class="orc-kpi-card">
      <div class="orc-kpi-icon" style="background:var(--accent-bg);color:var(--accent)"><i class="bi bi-file-earmark-text"></i></div>
      <div>
        <div class="orc-kpi-lbl">TOTAL EM PROPOSTAS</div>
        <div class="orc-kpi-val">${fmt(total)}</div>
        <div class="orc-kpi-sub">${budgets.length} ${budgets.length === 1 ? 'proposta' : 'propostas'} cadastradas</div>
      </div>
    </div>
    <div class="orc-kpi-card">
      <div class="orc-kpi-icon" style="background:var(--yellow-bg);color:var(--yellow)"><i class="bi bi-hourglass-split"></i></div>
      <div>
        <div class="orc-kpi-lbl">AGUARDANDO APROVAÇÃO</div>
        <div class="orc-kpi-val" style="color:var(--yellow)">${fmt(pendenteTotal)}</div>
        <div class="orc-kpi-sub">${pendentes.length} em aberto ${parcialCount ? `(${parcialCount} parciais)` : ''}</div>
      </div>
    </div>
    <div class="orc-kpi-card">
      <div class="orc-kpi-icon" style="background:var(--green-bg);color:var(--green)"><i class="bi bi-check2-circle"></i></div>
      <div>
        <div class="orc-kpi-lbl">CONVERTIDOS EM PROJETO</div>
        <div class="orc-kpi-val" style="color:var(--green)">${fmt(convertidoTotal)}</div>
        <div class="orc-kpi-sub">${convertidos.length} ${convertidos.length === 1 ? 'fechado' : 'fechados'} (${taxa}% conversão)</div>
      </div>
    </div>
  `;
}

function renderOrcChips(currentStatus) {
  const chipBar = document.getElementById('orcChipsBar');
  if (!chipBar) return;

  const totalCount = budgets.length;
  const pendenteCount = budgets.filter(b => b.status === 'Pendente').length;
  const parcialCount = budgets.filter(b => b.status === 'Parcial').length;
  const convertidoCount = budgets.filter(b => b.status === 'Convertido' || b.status === 'Aprovado').length;
  const recusadoCount = budgets.filter(b => b.status === 'Recusado').length;

  const chips = [
    { label: 'Todos', value: '', count: totalCount },
    { label: 'Pendentes', value: 'Pendente', count: pendenteCount },
    { label: 'Parciais', value: 'Parcial', count: parcialCount },
    { label: 'Convertidos', value: 'Convertido', count: convertidoCount },
    { label: 'Recusados', value: 'Recusado', count: recusadoCount }
  ];

  chipBar.innerHTML = chips.map(c => `
    <button class="orc-chip ${c.value === currentStatus ? 'active' : ''}" onclick="setOrcChipFilter('${c.value}')">
      ${c.label} <span class="orc-chip-count">${c.count}</span>
    </button>
  `).join('');
}

function setOrcChipFilter(statusVal) {
  const sel = document.getElementById('fOrcStatus');
  if (sel) sel.value = statusVal;
  pgReset('orcamentos');
  renderOrcamentos();
}

function toggleOrcActionsMenu(event, budgetId) {
  event.stopPropagation();
  const dropdown = document.getElementById('orcTableActionDropdown');
  if (!dropdown) return;

  if (dropdown.classList.contains('open') && dropdown._activeId === budgetId) {
    closeOrcActionsMenu();
    return;
  }

  const budget = budgets.find(b => b.id === budgetId);
  if (!budget) return;

  const isConvertido = (budget.status === 'Convertido');
  const docLabel = isConvertido ? 'Pedido' : 'Orçamento';

  dropdown._activeId = budgetId;
  dropdown.innerHTML = `
    ${!isConvertido ? `<button onclick="closeOrcActionsMenu();transformBudgetToProject(${budgetId})"><i class="bi bi-arrow-right-circle" style="color:var(--green)"></i> Faturar Orçamento</button>` : ''}
    <button onclick="closeOrcActionsMenu();downloadOrcamentoPDFDirect(${budgetId})"><i class="bi bi-file-pdf" style="color:var(--red)"></i> Visualizar ${docLabel} (PDF)</button>
    <button onclick="closeOrcActionsMenu();downloadOrcamentoPDFFile(${budgetId})"><i class="bi bi-download" style="color:var(--accent)"></i> Baixar Arquivo do ${docLabel}</button>
    <button onclick="closeOrcActionsMenu();shareOrcamentoPDF(${budgetId})"><i class="bi bi-share" style="color:#2563EB"></i> Compartilhar ${docLabel}</button>
    <button onclick="closeOrcActionsMenu();duplicateOrcamento(${budgetId})"><i class="bi bi-copy"></i> Duplicar ${isConvertido ? 'Pedido' : 'Proposta'}</button>
    <div class="dropdown-sep"></div>
    <button class="del" onclick="closeOrcActionsMenu();deleteOrcamento(${budgetId})"><i class="bi bi-trash"></i> Excluir ${docLabel}</button>
  `;

  const btnRect = event.currentTarget.getBoundingClientRect();
  const menuWidth = 190;
  let left = btnRect.right - menuWidth;
  if (left < 10) left = 10;
  let top = btnRect.bottom + 6;

  dropdown.style.top = `${top}px`;
  dropdown.style.left = `${left}px`;
  dropdown.classList.add('open');
}

function closeOrcActionsMenu() {
  const dropdown = document.getElementById('orcTableActionDropdown');
  if (dropdown) {
    dropdown.classList.remove('open');
    dropdown._activeId = null;
  }
}

document.addEventListener('click', (e) => {
  const dropdown = document.getElementById('orcTableActionDropdown');
  if (dropdown && dropdown.classList.contains('open') && !dropdown.contains(e.target)) {
    closeOrcActionsMenu();
  }
});

function clearOrcFilters() {
  const srch = document.getElementById('fOrcSearch');
  const cli = document.getElementById('fOrcClient');
  const st = document.getElementById('fOrcStatus');
  const yr = document.getElementById('fOrcYear');
  const mo = document.getElementById('fOrcMonth');
  if (srch) srch.value = '';
  if (cli) cli.value = '';
  if (st) st.value = '';
  if (yr) yr.value = '';
  if (mo) mo.value = '';
  pgReset('orcamentos');
  renderOrcamentos();
}

function orcPortalBadges(b) {
  let h = '';
  const acc = getValidAcceptance(b);
  if (acc) h += ` <span class="orc-badge-accept" title="Aceito no portal em ${fmtDateTimeBR(acc.at)} por ${escapeHtml(acc.name || '')}"><i class="bi bi-patch-check-fill"></i> Aceito pelo cliente</span>`;
  else if (b.clientChangeRequest) h += ` <span class="orc-badge-change" title="${escapeHtml(b.clientChangeRequest.message || '')}"><i class="bi bi-chat-left-text"></i> Pediu alteração</span>`;
  else if (b.showInPortal && b.status !== 'Convertido' && b.status !== 'Recusado' && !(b.validUntil && new Date(b.validUntil + 'T23:59:59') < new Date())) h += ` <span class="orc-badge-portal" title="Visível no Portal do Cliente, aguardando aceite"><i class="bi bi-globe2"></i> No portal</span>`;
  return h;
}

function renderOrcamentos() {
  const tbody = document.getElementById('orcTableBody');
  const mobileList = document.getElementById('orcMobileList');
  if(!tbody && !mobileList) return;
  const search = (document.getElementById('fOrcSearch')?.value || '').toLowerCase().trim();
  const clientFilter = document.getElementById('fOrcClient')?.value || '';
  const statusFilter = document.getElementById('fOrcStatus')?.value || '';
  const yearFilter = document.getElementById('fOrcYear')?.value || '';
  const monthFilter = document.getElementById('fOrcMonth')?.value || '';
  
  const colTh = document.getElementById('thOrcColName');
  if (colTh) {
    if (statusFilter === 'Convertido') {
      colTh.textContent = 'Pedido';
    } else if (statusFilter === 'Pendente' || statusFilter === 'Parcial' || statusFilter === 'Recusado') {
      colTh.textContent = 'Orçamento';
    } else {
      colTh.textContent = 'Orçamento / Pedido';
    }
  }

  const searchInp = document.getElementById('fOrcSearch');
  if (searchInp) {
    if (statusFilter === 'Convertido') {
      searchInp.placeholder = 'Buscar pedido…';
    } else if (statusFilter === 'Pendente' || statusFilter === 'Parcial' || statusFilter === 'Recusado') {
      searchInp.placeholder = 'Buscar orçamento…';
    } else {
      searchInp.placeholder = 'Buscar orçamento ou pedido…';
    }
  }

  renderOrcKpis();
  renderOrcChips(statusFilter);

  let filtered = [...budgets];
  
  if (search) {
    filtered = filtered.filter(b => 
      (b.title || '').toLowerCase().includes(search) || 
      (b.client || '').toLowerCase().includes(search) ||
      (b.number && String(b.number).includes(search)) ||
      fmt(b.total - (parseFloat(b.discount) || 0)).toLowerCase().includes(search)
    );
  }
  
  if (clientFilter) {
    filtered = filtered.filter(b => b.client === clientFilter);
  }
  
  if (statusFilter) {
    filtered = filtered.filter(b => b.status === statusFilter);
  }
  
  if (yearFilter) {
    filtered = filtered.filter(b => {
      const dt = parseDateSafe(b.date || b.validUntil);
      return dt ? String(dt.getFullYear()) === yearFilter : (b.date && b.date.startsWith(yearFilter));
    });
  }

  if (monthFilter) {
    filtered = filtered.filter(b => {
      const dt = parseDateSafe(b.date || b.validUntil);
      if (dt) {
        return String(dt.getMonth() + 1).padStart(2, '0') === monthFilter;
      }
      return b.date && b.date.includes(`-${monthFilter}-`);
    });
  }
  
  filtered.sort((a, b) => (b.number || b.id) - (a.number || a.id));

  const pgEl = document.getElementById('orcPagination');
  if (pgEl) pgEl.innerHTML = pgBarHtml('orcamentos', filtered.length, 'renderOrcamentos');

  if (!filtered.length) {
    const isFiltered = Boolean(search || clientFilter || statusFilter || yearFilter || monthFilter);
    if (tbody) tbody.innerHTML = `<tr><td colspan="7" style="text-align:center;color:var(--text3);padding:28px"><i class="bi bi-file-earmark-spreadsheet" style="font-size:26px;display:block;margin-bottom:8px;opacity:0.5"></i>Nenhum orçamento encontrado para os filtros selecionados${isFiltered ? `<br><button class="btn-clear-filter" onclick="clearOrcFilters()"><i class="bi bi-x-circle"></i> Limpar filtros</button>` : ''}</td></tr>` + pgFillerRowsHtml('orcamentos', 0, 7);
    if (mobileList) mobileList.innerHTML = `<div style="text-align:center;color:var(--text3);padding:24px;background:var(--surface);border:1px solid var(--border);border-radius:16px"><i class="bi bi-file-earmark-spreadsheet" style="font-size:28px;display:block;margin-bottom:6px;opacity:0.6"></i>Nenhum orçamento encontrado${isFiltered ? `<br><button class="btn-clear-filter" onclick="clearOrcFilters()"><i class="bi bi-x-circle"></i> Limpar filtros</button>` : ''}</div>` + pgFillerCardsHtml('orcamentos', 0, 150);
    return;
  }

  const pageItems = pgSlice(filtered, 'orcamentos');

  if (tbody) {
    tbody.innerHTML = pageItems.map(b => {
      const clientName = b.client || 'Sem cliente';
      const dStr = b.date ? new Date(b.date + (b.date.includes('T') ? '' : 'T12:00:00')).toLocaleDateString('pt-BR') : '—';
      const vStr = b.validUntil ? new Date(b.validUntil + (b.validUntil.includes('T') ? '' : 'T12:00:00')).toLocaleDateString('pt-BR') : '—';
      
      const showConvert = b.status !== 'Convertido';
      const isParcial = (b.status === 'Parcial');
      const convertBtn = showConvert 
        ? `<button class="btn ${isParcial ? 'btn-warning' : 'btn-success'} btn-sm" onclick="transformBudgetToProject(${b.id})" style="padding:4px 9px;font-size:11.5px" title="${isParcial ? 'Faturar restante desta proposta' : 'Transformar em Fatura (Projeto)'}"><i class="bi ${isParcial ? 'bi-plus-circle' : 'bi-arrow-right-circle'}"></i> ${isParcial ? 'Faturar Restante' : 'Faturar'}</button>`
        : `<span style="font-size:11px;color:var(--text3);font-weight:600;padding:4px 6px"><i class="bi bi-check-all" style="color:var(--green);font-size:13px"></i> Faturado</span>`;
        
      const netTotal = b.total - (parseFloat(b.discount) || 0);

      const isExpired = b.validUntil && b.status !== 'Convertido' && new Date(b.validUntil + 'T23:59:59') < new Date();
      const expiredBadge = (isExpired ? ' <span class="badge b-venc" style="font-size:9.5px">Vencido</span>' : '') + orcPortalBadges(b);

      return `
        <tr>
          <td>
            <div style="font-weight:600;color:var(--text);display:flex;align-items:center;gap:6px">
              ${b.number ? `<span style="color:var(--accent);background:var(--accent-bg);padding:1px 6px;border-radius:6px;font-family:'Outfit',sans-serif;font-weight:700;font-size:11px">#${b.number}</span>` : ''}
              <span>${b.title || 'Sem título'}</span>
            </div>
          </td>
          <td>
            <span class="kcard-avatar" style="background:${getClientColor(clientName)};display:inline-flex;margin-right:8px;vertical-align:middle;width:24px;height:24px;font-size:10px">${getInitials(clientName)}</span>
            <span style="font-weight:500">${clientName}</span>
          </td>
          <td style="font-size:12.5px;color:var(--text2)">${dStr}</td>
          <td style="font-size:12.5px;color:var(--text2)">${vStr}</td>
          <td style="font-family:'Outfit',sans-serif;font-weight:700;font-size:14px;color:var(--text);text-align:right;letter-spacing:-0.01em">${fmt(netTotal)}</td>
          <td><span class="b-orc-${b.status}">${b.status}</span>${expiredBadge}</td>
          <td style="text-align:right">
            <div style="display:inline-flex;gap:4px;justify-content:flex-end;width:100%;align-items:center">
              ${convertBtn}
              <button class="btn btn-ghost btn-sm" onclick="sendOrcamentoWhatsApp(${b.id})" style="padding:4px 8px;color:#25D366" title="Enviar WhatsApp"><i class="bi bi-whatsapp"></i></button>
              <button class="btn btn-ghost btn-sm" onclick="openOrcamentoModal(${b.id})" style="padding:4px 8px" title="Editar"><i class="bi bi-pencil"></i></button>
              <button class="btn btn-ghost btn-sm" onclick="toggleOrcActionsMenu(event, ${b.id})" style="padding:4px 7px" title="Mais Opções"><i class="bi bi-three-dots-vertical"></i></button>
            </div>
          </td>
        </tr>
      `;
    }).join('') + pgFillerRowsHtml('orcamentos', pageItems.length, 7);
  }

  if (mobileList) {
    mobileList.innerHTML = pageItems.map(b => {
      const clientName = b.client || 'Sem cliente';
      const dStr = b.date ? new Date(b.date + (b.date.includes('T') ? '' : 'T12:00:00')).toLocaleDateString('pt-BR') : '—';
      const vStr = b.validUntil ? new Date(b.validUntil + (b.validUntil.includes('T') ? '' : 'T12:00:00')).toLocaleDateString('pt-BR') : '—';
      const netTotal = b.total - (parseFloat(b.discount) || 0);
      const showConvert = b.status !== 'Convertido';
      const isParcial = (b.status === 'Parcial');
      const isExpired = b.validUntil && b.status !== 'Convertido' && new Date(b.validUntil + 'T23:59:59') < new Date();
      const expiredBadge = (isExpired ? ' <span class="badge b-venc" style="font-size:9px">Vencido</span>' : '') + orcPortalBadges(b);

      return `
        <div class="orc-card">
          <div class="orc-card-top">
            <div class="orc-card-title">
              ${b.number ? `<span class="orc-card-num">#${b.number}</span>` : ''}
              <span>${b.title || 'Sem título'}</span>
            </div>
            <div>
              <span class="b-orc-${b.status}">${b.status}</span>${expiredBadge}
            </div>
          </div>

          <div class="orc-card-client">
            <span class="kcard-avatar" style="background:${getClientColor(clientName)};display:inline-flex;width:24px;height:24px;font-size:10px">${getInitials(clientName)}</span>
            <span>${clientName}</span>
            ${b.projectType ? `<span class="badge" style="margin-left:auto;font-size:10px;background:${typeBg(b.projectType)};color:${typeColor(b.projectType)}">${b.projectType}</span>` : ''}
          </div>
          
          <div class="orc-card-dates" style="display:flex;justify-content:space-between;font-size:11.5px;color:var(--text3);margin:8px 0">
            <span>Data: <strong>${dStr}</strong></span>
            <span>Validade: <strong>${vStr}</strong></span>
          </div>

          <div class="orc-card-bottom" style="display:flex;justify-content:space-between;align-items:center;padding-top:8px;border-top:1px solid var(--border)">
            <div style="font-family:'Outfit',sans-serif;font-weight:700;font-size:15px;color:var(--text)">${fmt(netTotal)}</div>
            <div style="display:inline-flex;gap:4px;align-items:center">
              ${showConvert ? `<button class="btn ${isParcial ? 'btn-warning' : 'btn-success'} btn-sm" onclick="transformBudgetToProject(${b.id})" style="padding:4px 8px;font-size:11px"><i class="bi ${isParcial ? 'bi-plus-circle' : 'bi-arrow-right-circle'}"></i> ${isParcial ? 'Faturar Restante' : 'Faturar'}</button>` : ''}
              <button class="btn btn-ghost btn-sm" onclick="sendOrcamentoWhatsApp(${b.id})" style="padding:4px 7px;color:#25D366"><i class="bi bi-whatsapp"></i></button>
              <button class="btn btn-ghost btn-sm" onclick="openOrcamentoModal(${b.id})" style="padding:4px 7px"><i class="bi bi-pencil"></i></button>
              <button class="btn btn-ghost btn-sm" onclick="toggleOrcActionsMenu(event, ${b.id})" style="padding:4px 6px"><i class="bi bi-three-dots-vertical"></i></button>
            </div>
          </div>
        </div>
      `;
    }).join('') + pgFillerCardsHtml('orcamentos', pageItems.length, 150);
  }
}

function deleteOrcamento(id) {
  showConfirm('Deseja excluir este orçamento definitivamente?', () => {
    budgets = budgets.filter(b => b.id !== id);
    scheduleSync();
    renderOrcamentos();
    showToast('Orçamento excluído', 'info');
  });
}

function duplicateOrcamento(id) {
  const b = budgets.find(x => x.id === id);
  if (!b) return;

  const d = new Date();
  d.setDate(d.getDate() + 15);

  const copy = {
    id: Date.now(),
    number: getNextOrcNumber(),
    client: b.client,
    title: `${b.title} (cópia)`,
    date: today(),
    validUntil: d.toISOString().split('T')[0],
    status: 'Pendente',
    projectType: b.projectType || 'Residencial',
    notes: b.notes || '',
    items: (b.items || []).map((it, idx) => ({ ...it, id: Date.now() + idx })),
    attachments: Array.isArray(b.attachments) ? JSON.parse(JSON.stringify(b.attachments)) : [],
    showAttachments: b.showAttachments === true,
    discount: b.discount || 0,
    total: b.total || 0,
    deadline: b.deadline || '',
    paymentTerms: b.paymentTerms || '',
    scopeIn: b.scopeIn || '',
    scopeOut: b.scopeOut || '',
    showPix: b.showPix !== false,
    showAccept: b.showAccept === true
  };

  budgets.push(copy);
  scheduleSync();
  renderOrcamentos();
  showToast('Orçamento duplicado! Revise antes de enviar.', 'success');
  openOrcamentoModal(copy.id);
}

function printOrcamento() {
  window.print();
}

function addDays(dateStr, days) {
  const d = new Date(dateStr + (dateStr.includes('T') ? '' : 'T12:00:00'));
  d.setDate(d.getDate() + days);
  const year = d.getFullYear();
  const month = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

let faturarSelectedItems = [];
let faturarItemQtys = {};
let lastFaturadoProject = null;
let lastFaturadoBudget = null;
let currentFaturarDestination = 'new'; // 'new' | 'existing'
let lastFaturadoIsExisting = false;

function setFaturarDestination(mode) {
  const radio = document.getElementById(mode === 'existing' ? 'fatDestExist' : 'fatDestNew');
  if (radio && radio.disabled) return;
  if (radio) radio.checked = true;
  handleFatDestinationChange();
}

function handleFatDestinationChange() {
  const isExist = document.getElementById('fatDestExist')?.checked;
  currentFaturarDestination = isExist ? 'existing' : 'new';

  const wrapNew = document.getElementById('fatDestNewWrap');
  const wrapExist = document.getElementById('fatDestExistWrap');
  const titleWrap = document.getElementById('fatNewProjectTitleWrap');
  const existWrap = document.getElementById('fatExistingProjectWrap');

  if (isExist) {
    wrapNew?.classList.remove('active');
    wrapExist?.classList.add('active');
    titleWrap?.classList.add('d-none');
    existWrap?.classList.remove('d-none');
    handleExistingProjectSelected();
  } else {
    wrapNew?.classList.add('active');
    wrapExist?.classList.remove('active');
    titleWrap?.classList.remove('d-none');
    existWrap?.classList.add('d-none');
    updateFatExistingProjectPreview();
  }

  const id = parseInt(document.getElementById('fatOrcId')?.value || '0');
  const b = budgets.find(x => x.id === id);
  if (b) renderFaturarItemsList(b);
}

function handleExistingProjectSelected() {
  const projId = document.getElementById('fatExistingProjectSelect')?.value;
  if (!projId) {
    updateFatExistingProjectPreview();
    return;
  }
  const p = projects.find(x => x.id === parseInt(projId));
  if (!p) return;

  if (p.priority) document.getElementById('fatPriority').value = p.priority;
  if (p.date) document.getElementById('fatDeadline').value = p.date;
  updateFaturarPlanPreview();
  updateFatExistingProjectPreview();
}

function updateFatExistingProjectPreview() {
  const previewEl = document.getElementById('fatExistingProjectPreview');
  if (!previewEl) return;

  const isExist = (currentFaturarDestination === 'existing');
  if (!isExist) {
    previewEl.style.display = 'none';
    return;
  }

  const projId = document.getElementById('fatExistingProjectSelect')?.value;
  if (!projId) {
    previewEl.style.display = 'none';
    return;
  }

  const p = projects.find(x => x.id === parseInt(projId));
  if (!p) {
    previewEl.style.display = 'none';
    return;
  }

  const id = parseInt(document.getElementById('fatOrcId')?.value || '0');
  const b = budgets.find(x => x.id === id);
  const { selectedNetTotal } = getFaturarSelectedTotals(b);

  const curVal = parseFloat(p.value || 0);
  const addVal = selectedNetTotal;
  const newTotal = curVal + addVal;

  previewEl.style.display = 'flex';
  previewEl.innerHTML = `
    <div>
      <span style="color:var(--text3)">Atual:</span> <strong>${fmt(curVal)}</strong> 
      <span style="color:var(--text3);margin:0 4px">+</span> 
      <span style="color:var(--text3)">Novos itens:</span> <strong style="color:var(--accent)">${fmt(addVal)}</strong>
    </div>
    <div style="font-weight:700;font-size:12.5px;color:var(--text);display:flex;align-items:center;gap:4px">
      <span>Novo Total:</span>
      <span style="color:var(--accent);font-family:'Outfit',sans-serif;font-size:13.5px">${fmt(newTotal)}</span>
    </div>
  `;
}

function getFaturarSelectedTotals(b) {
  if (!b || !Array.isArray(b.items)) {
    return { selected: [], selectedSubtotal: 0, selectedDiscount: 0, selectedNetTotal: 0, isPartial: false };
  }
  const selected = b.items.filter(it => faturarSelectedItems.includes(it.id));
  const selectedSubtotal = selected.reduce((sum, it) => {
    const q = faturarItemQtys[it.id] || parseInt(it.qty || 1);
    return sum + (parseFloat(it.price || 0) * q);
  }, 0);
  const totalBudgetSub = b.items.reduce((sum, it) => sum + (parseFloat(it.price || 0) * parseInt(it.qty || 1)), 0);
  const budgetDiscount = parseFloat(b.discount) || 0;
  const selectedDiscount = totalBudgetSub > 0 ? Math.round(((selectedSubtotal / totalBudgetSub) * budgetDiscount) * 100) / 100 : 0;
  const selectedNetTotal = Math.max(0, selectedSubtotal - selectedDiscount);
  
  const isPartial = selected.length < b.items.length || selected.some(it => {
    const q = faturarItemQtys[it.id] || parseInt(it.qty || 1);
    return q < parseInt(it.qty || 1);
  });

  return { selected, selectedSubtotal, selectedDiscount, selectedNetTotal, isPartial };
}

function renderFaturarItemsList(b) {
  const container = document.getElementById('fatItemsList');
  const countEl = document.getElementById('fatSelectedCount');
  const totalEl = document.getElementById('fatSelectedTotal');
  const btnSelectAll = document.getElementById('btnFatSelectAll');
  const noticeEl = document.getElementById('fatConversionNoticeText');
  const confirmBtn = document.getElementById('btnConfirmFaturar');
  if (!container || !b || !Array.isArray(b.items)) return;

  const { selected, selectedSubtotal, selectedDiscount, selectedNetTotal, isPartial } = getFaturarSelectedTotals(b);

  container.innerHTML = b.items.map(item => {
    const isChecked = faturarSelectedItems.includes(item.id);
    const totalQty = parseInt(item.qty || 1);
    const curQty = Math.min(Math.max(1, faturarItemQtys[item.id] || totalQty), totalQty);
    faturarItemQtys[item.id] = curQty;
    const itemTotal = parseFloat(item.price || 0) * (isChecked ? curQty : totalQty);

    const qtyControl = totalQty > 1 ? `
      <div class="fat-qty-stepper" onclick="event.stopPropagation()">
        <button type="button" class="fat-qty-btn" onclick="changeFaturarItemQty(${item.id}, -1)" title="Diminuir quantidade">−</button>
        <span class="fat-qty-val">${curQty}/${totalQty}</span>
        <button type="button" class="fat-qty-btn" onclick="changeFaturarItemQty(${item.id}, 1)" title="Aumentar quantidade">+</button>
      </div>
    ` : `<div class="fat-item-qty">1 un</div>`;

    return `
      <div class="fat-item-row ${isChecked ? 'selected' : 'unselected'}" onclick="toggleFaturarItem(${item.id})">
        <input type="checkbox" class="fat-item-checkbox" ${isChecked ? 'checked' : ''} onclick="event.stopPropagation(); toggleFaturarItem(${item.id})">
        <div class="fat-item-info">
          <div class="fat-item-title">${escapeHtml(item.desc || 'Sem descrição')}</div>
          ${item.note ? `<div class="fat-item-sub">${escapeHtml(item.note)}</div>` : ''}
        </div>
        ${qtyControl}
        <div class="fat-item-price">${fmt(itemTotal)}</div>
      </div>
    `;
  }).join('');

  if (countEl) {
    countEl.textContent = `${selected.length} de ${b.items.length} ${b.items.length === 1 ? 'item selecionado' : 'itens selecionados'}`;
  }

  if (totalEl) {
    totalEl.textContent = fmt(selectedNetTotal);
  }

  if (btnSelectAll) {
    btnSelectAll.textContent = selected.length === b.items.length ? 'Desmarcar Todos' : 'Selecionar Todos';
  }

  if (noticeEl) {
    if (selected.length === 0) {
      noticeEl.innerHTML = '<span style="color:var(--red);font-weight:600"><i class="bi bi-exclamation-triangle"></i> Selecione ao menos 1 item para faturar.</span>';
    } else if (currentFaturarDestination === 'existing') {
      const projId = document.getElementById('fatExistingProjectSelect')?.value;
      const targetP = projects.find(x => x.id === parseInt(projId));
      const targetName = targetP ? escapeHtml(targetP.name) : 'o projeto existente';
      noticeEl.innerHTML = `<strong>Incorporar ao Projeto:</strong> Os itens selecionados (${fmt(selectedNetTotal)}) serão somados a <strong>${targetName}</strong>, mantendo as tarefas e saldo integrados.`;
    } else if (isPartial) {
      noticeEl.innerHTML = `<strong>Faturamento Parcial:</strong> O projeto será criado com os itens e quantidades selecionados (${fmt(selectedNetTotal)}). O orçamento continuará em aberto com o status <strong>Parcial</strong> e saldo remanescente.`;
    } else {
      noticeEl.innerHTML = `<strong>Faturamento Total:</strong> Todos os itens serão transformados no projeto (${fmt(selectedNetTotal)}) e a proposta será marcada como <strong>Convertida</strong>.`;
    }
  }

  if (confirmBtn) {
    const isValid = selected.length > 0 && selectedNetTotal > 0;
    confirmBtn.disabled = !isValid;
    confirmBtn.style.opacity = isValid ? '1' : '0.5';
    confirmBtn.style.cursor = isValid ? 'pointer' : 'not-allowed';
    confirmBtn.title = isValid ? 'Confirmar faturamento' : 'Selecione ao menos 1 item para faturar';
  }

  updateFatExistingProjectPreview();
}

function changeFaturarItemQty(itemId, delta) {
  const id = parseInt(document.getElementById('fatOrcId')?.value || '0');
  const b = budgets.find(x => x.id === id);
  if (!b) return;
  const item = b.items.find(x => x.id === itemId);
  if (!item) return;

  const totalQty = parseInt(item.qty || 1);
  let cur = faturarItemQtys[itemId] || totalQty;
  cur = Math.min(Math.max(1, cur + delta), totalQty);
  faturarItemQtys[itemId] = cur;

  if (!faturarSelectedItems.includes(itemId)) {
    faturarSelectedItems.push(itemId);
  }

  renderFaturarItemsList(b);
  handleFatConditionChange();
}

function toggleFaturarItem(itemId) {
  const id = parseInt(document.getElementById('fatOrcId')?.value || '0');
  const b = budgets.find(x => x.id === id);
  if (!b) return;

  if (faturarSelectedItems.includes(itemId)) {
    faturarSelectedItems = faturarSelectedItems.filter(x => x !== itemId);
  } else {
    faturarSelectedItems.push(itemId);
  }

  renderFaturarItemsList(b);
  handleFatConditionChange();
}

function toggleSelectAllFaturarItems() {
  const id = parseInt(document.getElementById('fatOrcId')?.value || '0');
  const b = budgets.find(x => x.id === id);
  if (!b || !Array.isArray(b.items)) return;

  if (faturarSelectedItems.length === b.items.length) {
    faturarSelectedItems = [];
  } else {
    faturarSelectedItems = b.items.map(it => it.id);
  }

  renderFaturarItemsList(b);
  handleFatConditionChange();
}

function findSuggestedProjectForBudget(b, clientProjs) {
  if (!b || !clientProjs || !clientProjs.length) return null;

  const bTitle = (b.title || '').toLowerCase().trim();

  // 1. Vinculado diretamente ao ID da proposta de origem
  const byOrigin = clientProjs.find(p => p.originBudgetId === b.id || (Array.isArray(b.convertedProjects) && b.convertedProjects.some(cp => cp.id === p.id)));
  if (byOrigin) return byOrigin;

  // 2. Nome idêntico ao título da proposta (ex: "Clinica Thafarel")
  if (bTitle) {
    const byExactName = clientProjs.find(p => (p.name || '').toLowerCase().trim() === bTitle);
    if (byExactName) return byExactName;

    // 3. Nome contém ou está contido no título da proposta
    const byPartialName = clientProjs.find(p => {
      const pName = (p.name || '').toLowerCase().trim();
      return pName && (bTitle.includes(pName) || pName.includes(bTitle));
    });
    if (byPartialName) return byPartialName;
  }

  // 4. Se só houver 1 projeto não-finalizado do cliente
  const activeProjs = clientProjs.filter(p => !['Finalizado', 'Concluído', 'Entregue'].includes(p.column));
  if (activeProjs.length === 1) return activeProjs[0];

  return null;
}

function transformBudgetToProject(id) {
  const b = budgets.find(x => x.id === id);
  if (!b) return;
  if (b.status === 'Convertido') return showToast('Orçamento já foi faturado (convertido)!', 'warning');
  if (!Array.isArray(b.items) || !b.items.length) return showToast('Este orçamento não possui itens para faturar!', 'warning');

  currentFaturarPlan = null;
  faturarSelectedItems = b.items.map(it => it.id);
  faturarItemQtys = {};
  b.items.forEach(it => {
    faturarItemQtys[it.id] = parseInt(it.qty || 1);
  });

  const netTotal = b.total - (parseFloat(b.discount) || 0);

  document.getElementById('fatOrcId').value = b.id;
  document.getElementById('fatOrcInfo').innerHTML = `
    <span><strong>#${b.number || b.id}</strong> · ${escapeHtml(b.title)} · ${escapeHtml(b.client)}</span>
    <span style="color:var(--accent);font-weight:800;font-size:14.5px">${fmt(netTotal)}</span>
  `;
  
  const projTitleInput = document.getElementById('fatProjectTitle');
  if (projTitleInput) {
    projTitleInput.value = b.title || `Projeto - ${b.client}`;
  }

  document.getElementById('fatPriority').value = 'Média';
  document.getElementById('fatDeadline').value = b.validUntil || addDays(today(), 15);
  
  const clientDueDay = getClientDueDay(b.client);
  const dueBadge = document.getElementById('fatClientDueBadge');
  const dueVal = document.getElementById('fatClientDueDayVal');
  if (dueBadge && dueVal) {
    if (clientDueDay) {
      dueVal.textContent = clientDueDay;
      dueBadge.style.display = 'block';
    } else {
      dueBadge.style.display = 'none';
    }
  }

  const condSel = document.getElementById('fatPayCondition');
  if (condSel) {
    condSel.value = clientDueDay ? 'pagamento_mensal' : '50_50';
  }

  // Configuração dos destinos (Novo Projeto vs Projeto Existente)
  currentFaturarDestination = 'new';
  const newRadio = document.getElementById('fatDestNew');
  if (newRadio) newRadio.checked = true;

  const clientProjs = projects.filter(p => !p.archived && (p.client || '').toLowerCase().trim() === (b.client || '').toLowerCase().trim());
  const existRadio = document.getElementById('fatDestExist');
  const existWrap = document.getElementById('fatDestExistWrap');
  const existDesc = document.getElementById('fatDestExistDesc');
  const existSel = document.getElementById('fatExistingProjectSelect');

  if (existRadio && existWrap && existSel) {
    if (clientProjs.length > 0) {
      existRadio.disabled = false;
      existWrap.classList.remove('disabled');

      const suggestedProj = findSuggestedProjectForBudget(b, clientProjs);

      if (existDesc) {
        existDesc.textContent = suggestedProj 
          ? `Sugestão: ${suggestedProj.name}` 
          : `${clientProjs.length} projeto(s) deste cliente`;
      }

      // Ordenar: sugestão em primeiro lugar, projetos ativos em seguida, finalizados por último
      const sortedProjs = [...clientProjs].sort((x, y) => {
        if (suggestedProj && x.id === suggestedProj.id) return -1;
        if (suggestedProj && y.id === suggestedProj.id) return 1;
        const isFinalX = ['Finalizado', 'Concluído', 'Entregue'].includes(x.column);
        const isFinalY = ['Finalizado', 'Concluído', 'Entregue'].includes(y.column);
        if (!isFinalX && isFinalY) return -1;
        if (isFinalX && !isFinalY) return 1;
        return (y.id || 0) - (x.id || 0);
      });

      existSel.innerHTML = 
        sortedProjs.map(p => {
          const isSuggested = suggestedProj && (p.id === suggestedProj.id);
          const tag = isSuggested ? ' (Recomendado)' : '';
          return `<option value="${p.id}" ${isSuggested ? 'selected' : ''}>${escapeHtml(p.name)} [${escapeHtml(p.column)}] — Atual: ${fmt(p.value || 0)}${tag}</option>`;
        }).join('');

      if (suggestedProj) {
        existSel.value = String(suggestedProj.id);
      }
    } else {
      existRadio.disabled = true;
      existWrap.classList.add('disabled');
      if (existDesc) existDesc.textContent = 'Nenhum projeto ativo deste cliente';
      existSel.innerHTML = '<option value="">Nenhum projeto ativo deste cliente no Kanban</option>';
    }
  }

  handleFatDestinationChange();
  renderFaturarItemsList(b);
  handleFatConditionChange();
  document.getElementById('faturarOverlay').classList.add('open');
}

function closeFaturarModal() {
  document.getElementById('faturarOverlay').classList.remove('open');
}

function handleFatConditionChange() {
  const cond = document.getElementById('fatPayCondition')?.value || '50_50';
  const wrap = document.getElementById('fatDynamicControls');
  if (!wrap) return;

  const id = parseInt(document.getElementById('fatOrcId')?.value || '0');
  const b = budgets.find(x => x.id === id);
  const { selectedNetTotal } = getFaturarSelectedTotals(b);
  const netTotal = selectedNetTotal;
  const deadline = document.getElementById('fatDeadline')?.value || addDays(today(), 15);
  const clientDueDay = getClientDueDay(b?.client);

  if (cond === '50_50') {
    const halfVal = Math.round((netTotal / 2) * 100) / 100;
    const defaultSecondDueDate = clientDueDay 
      ? calculateNextDueDateWithTargetDay(today(), clientDueDay, 1) 
      : (deadline || addDays(today(), 15));

    wrap.innerHTML = `
      <div style="display:flex;flex-direction:column;gap:8px">
        <div style="display:flex;justify-content:space-between;align-items:center;padding:6px 10px;background:var(--surface);border:1px solid var(--border);border-radius:8px">
          <span style="font-size:12.5px;font-weight:600">Entrada (50%): <strong style="color:var(--accent)">${fmt(halfVal)}</strong></span>
          <label style="display:inline-flex;align-items:center;gap:6px;font-size:12px;cursor:pointer;margin:0;font-weight:600">
            <input type="checkbox" id="fatEntryPaid" checked onchange="updateFaturarPlanPreview()" style="accent-color:var(--accent)">
            Já recebida hoje
          </label>
        </div>
        <div class="row2" id="fatEntryMethodWrap">
          <div class="fld" style="margin:0"><label class="flbl">Forma de Pagamento da Entrada</label>
            <select class="inp inp-sm" id="fatEntryMethod" onchange="updateFaturarPlanPreview()">
              <option value="Pix" selected>Pix</option>
              <option value="Cartão de Crédito">Cartão de Crédito</option>
              <option value="Cartão de Débito">Cartão de Débito</option>
              <option value="Dinheiro">Dinheiro</option>
              <option value="Boleto">Boleto</option>
              <option value="Transferência">Transferência</option>
            </select>
          </div>
          <div class="fld" style="margin:0"><label class="flbl">Data da Entrada</label>
            <input type="date" class="inp inp-sm" id="fatEntryDate" value="${today()}" onchange="updateFaturarPlanPreview()">
          </div>
        </div>
        <div class="row2">
          <div class="fld" style="margin:0">
            <label class="flbl"><i class="bi bi-calendar2-check" style="color:var(--accent)"></i> Vencimento do Saldo (50%)</label>
            <input type="date" class="inp inp-sm" id="fatSecondDueDate" value="${defaultSecondDueDate}" onchange="updateFaturarPlanPreview()">
          </div>
        </div>
      </div>
    `;
  } else if (cond === 'pagamento_mensal') {
    const targetDay = clientDueDay || 10;
    const baseToday = today();
    const todayDay = parseInt(baseToday.split('-')[2]);
    const startOffset = todayDay <= targetDay ? 0 : 1;
    const defaultDueDate = calculateNextDueDateWithTargetDay(baseToday, targetDay, startOffset);

    wrap.innerHTML = `
      <div style="display:flex;flex-direction:column;gap:8px">
        <div class="row2">
          <div class="fld" style="margin:0"><label class="flbl">Dia Fixo de Vencimento</label>
            <input type="number" min="1" max="31" class="inp inp-sm" id="fatSingleMonthlyDueDay" value="${targetDay}" onchange="updateFaturarPlanPreview()">
          </div>
          <div class="fld" style="margin:0"><label class="flbl">Data do Vencimento</label>
            <input type="date" class="inp inp-sm" id="fatSingleMonthlyDueDate" value="${defaultDueDate}" onchange="updateFaturarPlanPreview()">
          </div>
        </div>
        <div style="font-size:12px;color:var(--text2);padding:2px 2px;line-height:1.4">
          <i class="bi bi-info-circle" style="color:var(--accent)"></i> Cria 1 parcela mensal no valor do projeto (<strong>${fmt(netTotal)}</strong>). No momento do recebimento você poderá quitar o valor total ou receber parcialmente (o restante será reprogramado automaticamente).
        </div>
      </div>
    `;
  } else if (cond === 'mensal') {
    const targetDay = clientDueDay || 10;
    const baseToday = today();
    const todayDay = parseInt(baseToday.split('-')[2]);
    const startOffset = todayDay <= targetDay ? 0 : 1;
    const defaultFirstDate = calculateNextDueDateWithTargetDay(baseToday, targetDay, startOffset);

    wrap.innerHTML = `
      <div style="display:flex;flex-direction:column;gap:8px">
        <div class="row2">
          <div class="fld" style="margin:0"><label class="flbl">Quantidade de Parcelas</label>
            <select class="inp inp-sm" id="fatMonthlyParcCount" onchange="updateFaturarPlanPreview()">
              <option value="2">2x Mensais</option>
              <option value="3">3x Mensais</option>
              <option value="4" selected>4x Mensais</option>
              <option value="5">5x Mensais</option>
              <option value="6">6x Mensais</option>
              <option value="10">10x Mensais</option>
              <option value="12">12x Mensais</option>
            </select>
          </div>
          <div class="fld" style="margin:0"><label class="flbl">Dia Fixo de Vencimento</label>
            <input type="number" min="1" max="31" class="inp inp-sm" id="fatMonthlyDueDay" value="${targetDay}" onchange="updateFaturarPlanPreview()">
          </div>
        </div>
        <div class="fld" style="margin:0"><label class="flbl">1º Vencimento</label>
          <input type="date" class="inp inp-sm" id="fatMonthlyFirstDate" value="${defaultFirstDate}" onchange="updateFaturarPlanPreview()">
        </div>
      </div>
    `;
  } else if (cond === 'vista') {
    wrap.innerHTML = `
      <div style="display:flex;flex-direction:column;gap:8px">
        <div style="display:flex;justify-content:space-between;align-items:center;padding:6px 10px;background:var(--surface);border:1px solid var(--border);border-radius:8px">
          <span style="font-size:12.5px;font-weight:600">Total à Vista: <strong style="color:var(--accent)">${fmt(netTotal)}</strong></span>
          <label style="display:inline-flex;align-items:center;gap:6px;font-size:12px;cursor:pointer;margin:0;font-weight:600">
            <input type="checkbox" id="fatVistaPaid" checked onchange="updateFaturarPlanPreview()" style="accent-color:var(--accent)">
            Já recebido hoje
          </label>
        </div>
        <div class="row2">
          <div class="fld" style="margin:0"><label class="flbl">Forma de Pagamento</label>
            <select class="inp inp-sm" id="fatVistaMethod" onchange="updateFaturarPlanPreview()">
              <option value="Pix" selected>Pix</option>
              <option value="Cartão de Crédito">Cartão de Crédito</option>
              <option value="Cartão de Débito">Cartão de Débito</option>
              <option value="Dinheiro">Dinheiro</option>
              <option value="Boleto">Boleto</option>
              <option value="Transferência">Transferência</option>
            </select>
          </div>
          <div class="fld" style="margin:0"><label class="flbl">Data do Vencimento / Recebimento</label>
            <input type="date" class="inp inp-sm" id="fatVistaDate" value="${today()}" onchange="updateFaturarPlanPreview()">
          </div>
        </div>
      </div>
    `;
  } else if (cond === 'entrada_parc') {
    const defaultEntry = Math.round((netTotal * 0.3) * 100) / 100;
    const defaultFirstDueDate = clientDueDay 
      ? calculateNextDueDateWithTargetDay(today(), clientDueDay, 1) 
      : addDays(today(), 30);

    wrap.innerHTML = `
      <div style="display:flex;flex-direction:column;gap:8px">
        <div class="row2">
          <div class="fld" style="margin:0"><label class="flbl">Valor da Entrada (R$)</label>
            <input type="text" inputmode="decimal" class="inp inp-sm" id="fatCustomEntryAmount" value="${toBRLInputStr(defaultEntry)}" oninput="maskCurrencyInput(this);updateFaturarPlanPreview()">
          </div>
          <div class="fld" style="margin:0"><label class="flbl">Parcelas do Saldo</label>
            <select class="inp inp-sm" id="fatCustomParcCount" onchange="updateFaturarPlanPreview()">
              <option value="2" selected>2x no Saldo</option>
              <option value="3">3x no Saldo</option>
              <option value="4">4x no Saldo</option>
              <option value="5">5x no Saldo</option>
              <option value="6">6x no Saldo</option>
              <option value="10">10x no Saldo</option>
              <option value="12">12x no Saldo</option>
            </select>
          </div>
        </div>
        <div style="display:flex;justify-content:space-between;align-items:center;padding:6px 10px;background:var(--surface);border:1px solid var(--border);border-radius:8px">
          <label style="display:inline-flex;align-items:center;gap:6px;font-size:12px;cursor:pointer;margin:0;font-weight:600">
            <input type="checkbox" id="fatEntryPaid" checked onchange="updateFaturarPlanPreview()" style="accent-color:var(--accent)">
            Entrada já recebida hoje
          </label>
          <select class="inp inp-sm" id="fatEntryMethod" style="width:auto;padding:3px 8px;font-size:12px" onchange="updateFaturarPlanPreview()">
            <option value="Pix" selected>Pix</option>
            <option value="Cartão de Crédito">Cartão de Crédito</option>
            <option value="Dinheiro">Dinheiro</option>
            <option value="Boleto">Boleto</option>
          </select>
        </div>
        <div class="row2">
          <div class="fld" style="margin:0"><label class="flbl">1º Vencimento do Saldo</label>
            <input type="date" class="inp inp-sm" id="fatCustomFirstDueDate" value="${defaultFirstDueDate}" onchange="updateFaturarPlanPreview()">
          </div>
          <div class="fld" style="margin:0"><label class="flbl">Intervalo</label>
            <select class="inp inp-sm" id="fatCustomInterval" onchange="updateFaturarPlanPreview()">
              <option value="30" selected>Mensal (a cada 30 dias)</option>
              <option value="15">Quinzenal (a cada 15 dias)</option>
            </select>
          </div>
        </div>
      </div>
    `;
  } else if (cond === 'parcelado') {
    const targetDay = clientDueDay || 10;
    const baseToday = today();
    const todayDay = parseInt(baseToday.split('-')[2]);
    const startOffset = todayDay <= targetDay ? 0 : 1;
    const defaultFirstDueDate = calculateNextDueDateWithTargetDay(baseToday, targetDay, startOffset);

    wrap.innerHTML = `
      <div style="display:flex;flex-direction:column;gap:8px">
        <div class="row2">
          <div class="fld" style="margin:0"><label class="flbl">Quantidade de Parcelas</label>
            <select class="inp inp-sm" id="fatDirectParcCount" onchange="updateFaturarPlanPreview()">
              <option value="2">2x</option>
              <option value="3" selected>3x</option>
              <option value="4">4x</option>
              <option value="5">5x</option>
              <option value="6">6x</option>
              <option value="10">10x</option>
              <option value="12">12x</option>
            </select>
          </div>
          <div class="fld" style="margin:0"><label class="flbl">1º Vencimento</label>
            <input type="date" class="inp inp-sm" id="fatDirectFirstDueDate" value="${defaultFirstDueDate}" onchange="updateFaturarPlanPreview()">
          </div>
        </div>
        <div class="fld" style="margin:0"><label class="flbl">Intervalo entre Parcelas</label>
          <select class="inp inp-sm" id="fatDirectInterval" onchange="updateFaturarPlanPreview()">
            <option value="30" selected>Mensal (a cada 30 dias)</option>
            <option value="15">Quinzenal (a cada 15 dias)</option>
          </select>
        </div>
      </div>
    `;
  }

  updateFaturarPlanPreview();
}

function calculateFaturarPlan(netTotal, deadline) {
  const cond = document.getElementById('fatPayCondition')?.value || '50_50';
  let installments = [];
  let payments = [];

  const id = parseInt(document.getElementById('fatOrcId')?.value || '0');
  const b = budgets.find(x => x.id === id);
  const clientDueDay = getClientDueDay(b?.client);

  if (cond === '50_50') {
    const halfVal = Math.round((netTotal / 2) * 100) / 100;
    const restVal = Math.round((netTotal - halfVal) * 100) / 100;
    const isEntryPaid = document.getElementById('fatEntryPaid')?.checked ?? true;
    const entryMethod = document.getElementById('fatEntryMethod')?.value || 'Pix';
    const entryDate = document.getElementById('fatEntryDate')?.value || today();
    const secondDueDate = document.getElementById('fatSecondDueDate')?.value || (clientDueDay ? calculateNextDueDateWithTargetDay(today(), clientDueDay, 1) : (deadline || addDays(today(), 15)));

    const inst1Id = Date.now();
    const inst2Id = Date.now() + 1;

    const inst1 = {
      id: inst1Id,
      number: 1,
      desc: 'Entrada (50%)',
      amount: halfVal,
      dueDate: entryDate,
      status: isEntryPaid ? 'Pago' : 'Pendente',
      paidDate: isEntryPaid ? entryDate : null,
      method: isEntryPaid ? entryMethod : null
    };

    const inst2 = {
      id: inst2Id,
      number: 2,
      desc: 'Saldo na Entrega (50%)',
      amount: restVal,
      dueDate: secondDueDate,
      status: 'Pendente'
    };

    installments = [inst1, inst2];

    if (isEntryPaid) {
      payments.push({
        id: inst1Id,
        installmentId: inst1Id,
        amount: halfVal,
        date: entryDate,
        method: entryMethod,
        desc: 'Entrada (50%)'
      });
    }
  } else if (cond === 'pagamento_mensal') {
    const targetDay = parseInt(document.getElementById('fatSingleMonthlyDueDay')?.value) || (clientDueDay || 10);
    const dueDate = document.getElementById('fatSingleMonthlyDueDate')?.value || calculateNextDueDateWithTargetDay(today(), targetDay, 1);

    installments.push({
      id: Date.now(),
      number: 1,
      desc: 'Mensalidade do Projeto',
      amount: netTotal,
      dueDate: dueDate,
      status: 'Pendente'
    });
  } else if (cond === 'mensal') {
    const count = parseInt(document.getElementById('fatMonthlyParcCount')?.value || '4');
    const targetDay = parseInt(document.getElementById('fatMonthlyDueDay')?.value) || (clientDueDay || 10);
    const firstDate = document.getElementById('fatMonthlyFirstDate')?.value || calculateNextDueDateWithTargetDay(today(), targetDay, 1);
    
    let runningId = Date.now();
    const perParc = Math.floor((netTotal / count) * 100) / 100;
    const diff = Math.round((netTotal - (perParc * count)) * 100) / 100;

    for (let i = 0; i < count; i++) {
      const isLast = (i === count - 1);
      const pVal = isLast ? Math.round((perParc + diff) * 100) / 100 : perParc;
      const pDate = calculateNextDueDateWithTargetDay(firstDate, targetDay, i);
      
      installments.push({
        id: runningId++,
        number: i + 1,
        desc: `${i + 1}ª Parcela`,
        amount: pVal,
        dueDate: pDate,
        status: 'Pendente'
      });
    }
  } else if (cond === 'vista') {
    const isPaid = document.getElementById('fatVistaPaid')?.checked ?? true;
    const method = document.getElementById('fatVistaMethod')?.value || 'Pix';
    const vDate = document.getElementById('fatVistaDate')?.value || today();
    const instId = Date.now();

    installments.push({
      id: instId,
      number: 1,
      desc: 'Pagamento Integral À Vista',
      amount: netTotal,
      dueDate: vDate,
      status: isPaid ? 'Pago' : 'Pendente',
      paidDate: isPaid ? vDate : null,
      method: isPaid ? method : null
    });

    if (isPaid) {
      payments.push({
        id: instId,
        installmentId: instId,
        amount: netTotal,
        date: vDate,
        method: method,
        desc: 'Pagamento Integral À Vista'
      });
    }
  } else if (cond === 'entrada_parc') {
    const entryAmount = parseBRL(document.getElementById('fatCustomEntryAmount')?.value || '0');
    const validEntry = Math.min(Math.max(0, entryAmount), netTotal);
    const count = parseInt(document.getElementById('fatCustomParcCount')?.value || '2');
    const isEntryPaid = document.getElementById('fatEntryPaid')?.checked ?? true;
    const entryMethod = document.getElementById('fatEntryMethod')?.value || 'Pix';
    const firstDate = document.getElementById('fatCustomFirstDueDate')?.value || addDays(today(), 30);
    const intervalDays = parseInt(document.getElementById('fatCustomInterval')?.value || '30');

    let runningId = Date.now();

    if (validEntry > 0) {
      const entryInstId = runningId++;
      installments.push({
        id: entryInstId,
        number: 1,
        desc: 'Entrada',
        amount: validEntry,
        dueDate: today(),
        status: isEntryPaid ? 'Pago' : 'Pendente',
        paidDate: isEntryPaid ? today() : null,
        method: isEntryPaid ? entryMethod : null
      });

      if (isEntryPaid) {
        payments.push({
          id: entryInstId,
          installmentId: entryInstId,
          amount: validEntry,
          date: today(),
          method: entryMethod,
          desc: 'Entrada'
        });
      }
    }

    const restTotal = Math.max(0, netTotal - validEntry);
    if (restTotal > 0 && count > 0) {
      const perParc = Math.round((restTotal / count) * 100) / 100;
      let accum = 0;
      for (let i = 1; i <= count; i++) {
        const pVal = (i === count) ? Math.round((restTotal - accum) * 100) / 100 : perParc;
        accum += pVal;
        const pDate = addDays(firstDate, (i - 1) * intervalDays);
        installments.push({
          id: runningId++,
          number: installments.length + 1,
          desc: `${i + (validEntry > 0 ? 1 : 0)}ª Parcela`,
          amount: pVal,
          dueDate: pDate,
          status: 'Pendente'
        });
      }
    }
  } else if (cond === 'parcelado') {
    const count = parseInt(document.getElementById('fatDirectParcCount')?.value || '3');
    const firstDate = document.getElementById('fatDirectFirstDueDate')?.value || addDays(today(), 30);
    const intervalDays = parseInt(document.getElementById('fatDirectInterval')?.value || '30');

    let runningId = Date.now();
    const perParc = Math.round((netTotal / count) * 100) / 100;
    let accum = 0;

    for (let i = 1; i <= count; i++) {
      const pVal = (i === count) ? Math.round((netTotal - accum) * 100) / 100 : perParc;
      accum += pVal;
      const pDate = addDays(firstDate, (i - 1) * intervalDays);
      installments.push({
        id: runningId++,
        number: i,
        desc: `${i}ª Parcela`,
        amount: pVal,
        dueDate: pDate,
        status: 'Pendente'
      });
    }
  }

  const paid = payments.reduce((s, x) => s + parseFloat(x.amount || 0), 0);
  return { installments, payments, paid };
}

let currentFaturarPlan = null;

function updateFaturarPlanPreview(keepEdits = false) {
  const id = parseInt(document.getElementById('fatOrcId')?.value || '0');
  const b = budgets.find(x => x.id === id);
  if (!b) return;

  const { selectedNetTotal } = getFaturarSelectedTotals(b);
  const netTotal = selectedNetTotal;
  const deadline = document.getElementById('fatDeadline')?.value || addDays(today(), 15);

  if (!keepEdits || !currentFaturarPlan || !Array.isArray(currentFaturarPlan.installments)) {
    currentFaturarPlan = calculateFaturarPlan(netTotal, deadline);
  }

  const preview = document.getElementById('fatInstallmentsPreview');
  const sumEl = document.getElementById('fatSummaryTotal');
  if (sumEl) sumEl.textContent = `Total: ${fmt(netTotal)}`;

  if (!preview) return;

  if (!currentFaturarPlan || !currentFaturarPlan.installments.length) {
    preview.innerHTML = `<div style="text-align:center;color:var(--text3);padding:10px;font-size:12px">Nenhuma parcela a ser gerada (selecione os itens acima).</div>`;
    return;
  }

  preview.innerHTML = currentFaturarPlan.installments.map((inst, idx) => {
    const isPaid = inst.status === 'Pago';
    return `
      <div style="display:flex;justify-content:space-between;align-items:center;padding:8px 12px;background:var(--surface);border:1px solid ${isPaid ? 'rgba(22,163,74,0.35)' : 'var(--border)'};border-radius:8px;font-size:12px;gap:8px;flex-wrap:wrap">
        <div style="display:flex;align-items:center;gap:10px;flex:1;min-width:200px">
          <span style="display:inline-flex;align-items:center;justify-content:center;width:22px;height:22px;border-radius:50%;background:${isPaid ? 'rgba(22,163,74,0.15)' : 'var(--surface2)'};color:${isPaid ? 'var(--green)' : 'var(--text3)'};font-size:11px;font-weight:700">${inst.number}</span>
          <div style="display:flex;flex-direction:column;gap:3px;flex:1">
            <div style="font-weight:600;color:var(--text);display:flex;align-items:center;gap:6px">
              <input type="text" class="inp inp-sm" style="padding:1px 6px;font-size:12px;height:24px;border-radius:6px;width:150px;background:transparent;border:1px solid transparent;font-weight:600;color:var(--text)" value="${escapeHtml(inst.desc)}" onchange="changeFaturarInstDesc(${idx}, this.value)" onfocus="this.style.background='var(--surface2)';this.style.borderColor='var(--border)'" onblur="this.style.background='transparent';this.style.borderColor='transparent'" title="Clique para editar a descrição">
              <span class="badge" style="font-size:9.5px;padding:1px 6px;background:${isPaid ? 'rgba(22,163,74,0.15)' : 'var(--surface2)'};color:${isPaid ? 'var(--green)' : 'var(--text3)'}">${isPaid ? '✓ Já Pago' : '⏳ Pendente'}</span>
            </div>
            <div style="display:inline-flex;align-items:center;gap:6px;font-size:11px;color:var(--text2)">
              <i class="bi bi-calendar3" style="color:var(--accent)"></i>
              <span>Vencimento:</span>
              <input type="date" class="inp inp-sm" style="padding:1px 6px;font-size:11.5px;height:24px;border-radius:6px;width:125px;background:var(--surface2);border:1px solid var(--border);color:var(--text);cursor:pointer" value="${inst.dueDate || ''}" onchange="changeFaturarInstDate(${idx}, this.value)" title="Clique para editar a data de vencimento desta parcela">
            </div>
          </div>
        </div>
        <div style="text-align:right">
          <input type="text" inputmode="decimal" class="inp inp-sm" style="width:115px;text-align:right;font-family:'Outfit',sans-serif;font-weight:700;font-size:13px;padding:2px 6px;height:28px;color:${isPaid ? 'var(--green)' : 'var(--accent)'};background:var(--surface2);border:1px solid var(--border);border-radius:6px" value="${toBRLInputStr(inst.amount)}" oninput="maskCurrencyInput(this)" onchange="changeFaturarInstAmount(${idx}, this.value)" title="Clique para alterar o valor desta parcela">
        </div>
      </div>
    `;
  }).join('');
}

function changeFaturarInstDesc(index, newDesc) {
  if (!currentFaturarPlan || !currentFaturarPlan.installments || !currentFaturarPlan.installments[index]) return;
  currentFaturarPlan.installments[index].desc = newDesc || `Parcela ${index + 1}`;
}

function changeFaturarInstAmount(index, valStr) {
  if (!currentFaturarPlan || !currentFaturarPlan.installments || !currentFaturarPlan.installments[index]) return;
  const newAmt = parseCurrencyInput(valStr) || 0;
  currentFaturarPlan.installments[index].amount = newAmt;

  const id = parseInt(document.getElementById('fatOrcId')?.value || '0');
  const b = budgets.find(x => x.id === id);
  const { selectedNetTotal } = getFaturarSelectedTotals(b);
  const netTotal = selectedNetTotal;

  // Se houver 2 parcelas e o usuário editou a 1ª, calcula a 2ª com a diferença automaticamente
  if (currentFaturarPlan.installments.length === 2 && index === 0) {
    const diff = Math.max(0, Math.round((netTotal - newAmt) * 100) / 100);
    currentFaturarPlan.installments[1].amount = diff;
  }

  // Se a parcela estava marcada como paga, atualiza o valor do pagamento
  const inst = currentFaturarPlan.installments[index];
  if (inst.status === 'Pago' && Array.isArray(currentFaturarPlan.payments)) {
    const pay = currentFaturarPlan.payments.find(p => p.id === inst.id || p.desc === inst.desc);
    if (pay) pay.amount = newAmt;
  }

  updateFaturarPlanPreview(true);
}

function changeFaturarInstDate(index, newDate) {
  if (!currentFaturarPlan || !currentFaturarPlan.installments || !currentFaturarPlan.installments[index]) return;
  currentFaturarPlan.installments[index].dueDate = newDate;

  const inst = currentFaturarPlan.installments[index];
  if (inst.status === 'Pago') {
    inst.paidDate = newDate;
    if (Array.isArray(currentFaturarPlan.payments)) {
      const pay = currentFaturarPlan.payments.find(p => p.id === inst.id || p.desc === inst.desc);
      if (pay) pay.date = newDate;
    }
  }
}

function confirmFaturarOrcamento() {
  const id = parseInt(document.getElementById('fatOrcId').value);
  const b = budgets.find(x => x.id === id);
  if (!b) return closeFaturarModal();

  const { selected, selectedDiscount, selectedNetTotal, isPartial } = getFaturarSelectedTotals(b);
  if (!selected.length) {
    return showToast('Selecione pelo menos um item para faturar!', 'warning');
  }

  const isExisting = (currentFaturarDestination === 'existing');
  let targetProject = null;

  if (isExisting) {
    const selectedProjId = document.getElementById('fatExistingProjectSelect')?.value;
    if (!selectedProjId) {
      return showToast('Selecione um projeto existente para incorporar os itens!', 'warning');
    }
    targetProject = projects.find(x => x.id === parseInt(selectedProjId));
    if (!targetProject) {
      return showToast('Projeto selecionado não foi encontrado!', 'error');
    }
  }

  const projName = isExisting 
    ? targetProject.name 
    : (document.getElementById('fatProjectTitle')?.value.trim() || b.title || `Projeto - ${b.client}`);
  const priority = document.getElementById('fatPriority').value;
  const deadline = document.getElementById('fatDeadline').value;
  if (!deadline) return showToast('Informe o prazo de entrega', 'warning');

  const products = selected.map((item, idx) => {
    const selQty = faturarItemQtys[item.id] || parseInt(item.qty || 1);
    return {
      id: Date.now() + idx,
      name: selQty > 1 ? `${item.desc} (x${selQty})` : item.desc,
      price: parseFloat(item.price) * selQty
    };
  });

  const subtasks = selected.map((item, idx) => {
    const selQty = faturarItemQtys[item.id] || parseInt(item.qty || 1);
    return {
      id: Date.now() + idx + 1,
      text: selQty > 1 ? `${item.desc} (x${selQty})` : item.desc,
      done: false,
      current: false
    };
  });

  const value = selectedNetTotal;

  if (!currentFaturarPlan || !Array.isArray(currentFaturarPlan.installments)) {
    currentFaturarPlan = calculateFaturarPlan(value, deadline);
  }

  const installments = currentFaturarPlan.installments;
  const payments = currentFaturarPlan.payments || [];
  const paid = payments.reduce((s, x) => s + parseFloat(x.amount || 0), 0);
  const condition = document.getElementById('fatPayCondition')?.value || '50_50';

  if (isExisting) {
    // ════════════════════════════════════════════════════════
    // INCORPORAR NO PROJETO EXISTENTE
    // ════════════════════════════════════════════════════════
    targetProject.products = [...(targetProject.products || []), ...products];
    targetProject.product = targetProject.products.map(p => p.name).join(', ');
    targetProject.subtasks = [...(targetProject.subtasks || []), ...subtasks];
    targetProject.value = (parseFloat(targetProject.value) || 0) + value;
    
    // Anexar parcelas e pagamentos
    targetProject.installments = [...(targetProject.installments || []), ...installments];
    targetProject.payments = [...(targetProject.payments || []), ...payments];
    targetProject.paid = (targetProject.payments || []).reduce((s, x) => s + parseFloat(x.amount || 0), 0);
    
    if (deadline && (!targetProject.date || deadline > targetProject.date)) {
      targetProject.date = deadline;
    }
    if (priority) targetProject.priority = priority;
    
    if (!targetProject.originBudgetId) {
      targetProject.originBudgetId = b.id;
      targetProject.originBudgetNumber = b.number || b.id;
    }

    if (typeof reconcileProjectFinancials === 'function') {
      reconcileProjectFinancials(targetProject);
    }
  } else {
    // ════════════════════════════════════════════════════════
    // CRIAR NOVO PROJETO
    // ════════════════════════════════════════════════════════
    const newProj = {
      id: Date.now(),
      name: projName,
      client: b.client,
      image: '',
      driveLink: '',
      originBudgetId: b.id,
      originBudgetNumber: b.number || b.id,
      value: value,
      payments: payments,
      paid: paid,
      installments: installments,
      paymentCondition: condition,
      products: products,
      product: products.map(p => p.name).join(', '),
      type: b.projectType || 'Outro',
      priority: priority,
      column: 'Briefing',
      date: deadline,
      note: b.notes ? `Observações da Proposta:\n${b.notes}` : '',
      subtasks: subtasks,
      archived: false,
      createdAt: Date.now()
    };
    projects.push(newProj);
    targetProject = newProj;
  }

  // Calcular itens remanescentes do orçamento
  let isFullyConverted = true;
  const newBudgetItems = [];

  b.items.forEach(it => {
    const isSelected = faturarSelectedItems.includes(it.id);
    const totalQty = parseInt(it.qty || 1);
    const selQty = isSelected ? (faturarItemQtys[it.id] || totalQty) : 0;
    const remQty = totalQty - selQty;

    if (remQty > 0) {
      isFullyConverted = false;
      newBudgetItems.push({
        ...it,
        qty: remQty
      });
    }
  });

  // Histórico da Proposta
  if (!Array.isArray(b.history)) b.history = [];
  b.history.unshift({
    id: Date.now(),
    date: today(),
    time: new Date().toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' }),
    projectId: targetProject.id,
    projectName: targetProject.name,
    isExistingProject: isExisting,
    value: value,
    items: selected.map(it => {
      const q = faturarItemQtys[it.id] || parseInt(it.qty || 1);
      return `${it.desc} (x${q})`;
    })
  });

  // Projetos Vinculados
  if (!Array.isArray(b.convertedProjects)) b.convertedProjects = [];
  const existingConverted = b.convertedProjects.find(cp => cp.id === targetProject.id);
  if (!existingConverted) {
    b.convertedProjects.push({
      id: targetProject.id,
      name: targetProject.name,
      value: value,
      date: today()
    });
  } else {
    existingConverted.value = (parseFloat(existingConverted.value) || 0) + value;
  }

  if (isFullyConverted) {
    b.status = 'Convertido';
  } else {
    b.items = newBudgetItems;
    b.total = newBudgetItems.reduce((s, it) => s + (parseFloat(it.price || 0) * parseInt(it.qty || 1)), 0);
    b.discount = Math.max(0, Math.round(((parseFloat(b.discount) || 0) - selectedDiscount) * 100) / 100);
    b.status = 'Parcial';
  }

  lastFaturadoProject = targetProject;
  lastFaturadoBudget = b;
  lastFaturadoIsExisting = isExisting;

  scheduleSync();
  closeFaturarModal();
  renderOrcamentos();
  openFaturarSuccessModal(targetProject, b, isFullyConverted, isExisting);
}

function openFaturarSuccessModal(proj, budget, isFullyConverted, isExisting = false) {
  const overlay = document.getElementById('faturarSuccessOverlay');
  if (!overlay) return;

  const titleEl = document.getElementById('fatSuccessTitle');
  const msgEl = document.getElementById('fatSuccessMsg');
  const detailsEl = document.getElementById('fatSuccessDetails');

  if (titleEl) {
    titleEl.textContent = isExisting
      ? 'Itens Incorporados ao Projeto com Sucesso!'
      : (isFullyConverted ? 'Orçamento Faturado com Sucesso!' : 'Projeto Criado (Faturamento Parcial)!');
  }
  if (msgEl) {
    if (isExisting) {
      msgEl.innerHTML = `Os itens selecionados foram adicionados ao projeto existente <strong>${escapeHtml(proj.name)}</strong> no Kanban.`;
    } else {
      msgEl.innerHTML = isFullyConverted 
        ? `A proposta <strong>#${budget.number || budget.id}</strong> foi convertida integralmente em projeto no Kanban.`
        : `O projeto <strong>${escapeHtml(proj.name)}</strong> foi gerado e a proposta <strong>#${budget.number || budget.id}</strong> continua em aberto como <strong>Parcial</strong>.`;
    }
  }
  if (detailsEl) {
    const deadlineStr = proj.date ? new Date(proj.date + 'T12:00:00').toLocaleDateString('pt-BR') : 'A definir';
    detailsEl.innerHTML = `
      <div><strong>Cliente:</strong> ${escapeHtml(proj.client)}</div>
      <div><strong>Projeto:</strong> ${escapeHtml(proj.name)} ${isExisting ? '<span class="badge b-alta" style="font-size:10px;margin-left:4px;padding:2px 6px">Projeto Atualizado</span>' : ''}</div>
      <div><strong>Valor Total do Projeto:</strong> <strong style="color:var(--accent)">${fmt(proj.value)}</strong> (${(proj.products || []).length} ${(proj.products || []).length === 1 ? 'item' : 'itens'})</div>
      <div><strong>Prazo de Entrega:</strong> ${deadlineStr}</div>
    `;
  }

  overlay.classList.add('open');
}

function closeFaturarSuccessModal() {
  document.getElementById('faturarSuccessOverlay')?.classList.remove('open');
}

function sendFaturarWhatsAppConfirmation() {
  if (!lastFaturadoProject) return;
  const p = lastFaturadoProject;
  const cl = clients.find(c => c.name.toLowerCase().trim() === p.client.toLowerCase().trim());
  const phone = cl?.phone ? cl.phone.replace(/\D/g, '') : '';
  
  const firstName = p.client.split(' ')[0];
  const itemsText = (p.products || []).map(prod => `  • ${prod.name} (${fmt(prod.price)})`).join('\n');
  const deadlineStr = p.date ? new Date(p.date + 'T12:00:00').toLocaleDateString('pt-BR') : 'A combinar';
  
  let payCondText = 'Conforme acordado';
  if (p.paymentCondition === '50_50') payCondText = '50% Entrada + 50% na Entrega';
  else if (p.paymentCondition === 'vista') payCondText = 'À Vista';
  else if (p.paymentCondition === 'entrada_parc') payCondText = 'Entrada + Parcelas do Saldo';
  else if (p.paymentCondition === 'parcelado') payCondText = 'Parcelamento';

  const isExisting = lastFaturadoIsExisting;

  const msg = isExisting ? `Olá, *${firstName}*! Tudo bem?

Confirmamos a atualização dos serviços no seu projeto *${p.name}*! 🎉

📋 *Serviços Contratados:*
${itemsText}

💰 *Valor Total do Projeto:* ${fmt(p.value)}
📅 *Prazo Estimado de Entrega:* ${deadlineStr}

Já estamos dando andamento! Qualquer dúvida, estamos à total disposição. ✨`
: `Olá, *${firstName}*! Tudo bem?

Confirmamos o início do seu projeto *${p.name}*! 🎉

📋 *Serviços Contratados:*
${itemsText}

💰 *Valor Total:* ${fmt(p.value)}
💳 *Condição de Pagamento:* ${payCondText}
📅 *Prazo Estimado de Entrega:* ${deadlineStr}

Já estamos iniciando os trabalhos! Qualquer dúvida, estamos à total disposição. ✨`;

  const url = `https://api.whatsapp.com/send?phone=${phone ? '55' + phone : ''}&text=${encodeURIComponent(msg)}`;
  window.open(url, '_blank');
}

function goToKanbanProject() {
  closeFaturarSuccessModal();
  window.location.href = 'index.html';
}

function sendOrcamentoWhatsApp(id) {
  const b = budgets.find(x => x.id === id);
  if (!b) return;
  const cl = clients.find(c => c.name.toLowerCase().trim() === b.client.toLowerCase().trim());
  const phone = cl?.phone ? cl.phone.replace(/\D/g, '') : '';
  
  const itemsText = b.items.map(item => `• *${item.desc}* (x${item.qty}): ${fmt(item.price * item.qty)}`).join('\n');
  const netTotal = b.total - (parseFloat(b.discount) || 0);
  const firstName = b.client.split(' ')[0];
  const isConvertido = (b.status === 'Convertido');
  
  const msg = isConvertido ? `Olá, *${firstName}*! Tudo bem?

Confirmamos os detalhes do seu *Pedido #${b.number || b.id}* (*${b.title}*):

${itemsText}

${b.discount ? `*Total dos Itens:* ${fmt(b.total)}\n*Desconto:* -${fmt(b.discount)}\n` : ''}*Valor Total do Pedido:* ${fmt(netTotal)}
${b.notes ? `\n*Condições e Observações:*\n_${b.notes}_` : ''}

Seu projeto já está em andamento no nosso cronograma! Qualquer dúvida estamos à total disposição. ✨`
: `Olá, *${firstName}*!
  
Seguem os detalhes da Proposta Comercial *${b.title}*:

${itemsText}

${b.discount ? `*Total dos Itens:* ${fmt(b.total)}\n*Desconto:* -${fmt(b.discount)}\n` : ''}*Valor Final da Proposta:* ${fmt(netTotal)}
*Validade:* ${b.validUntil ? new Date(b.validUntil + 'T12:00:00').toLocaleDateString('pt-BR') : '—'}
${b.notes ? `\n*Condições e Observações:*\n_${b.notes}_` : ''}

Fico à disposição para qualquer dúvida ou para prosseguirmos com a contratação!`;

  // Orçamento liberado no portal: a mensagem leva o link para ver e aceitar online
  const portalLink = (!isConvertido && b.showInPortal && !getValidAcceptance(b)) ? getOrcPortalLink(b) : '';
  const fullMsg = portalLink
    ? `${msg}\n\n👉 *Para ver todos os detalhes e aceitar online, acesse seu portal:*\n${portalLink}`
    : msg;

  const url = `https://api.whatsapp.com/send?phone=${phone ? '55' + phone : ''}&text=${encodeURIComponent(fullMsg)}`;
  window.open(url, '_blank');
}

function getOrcamentoPdfFilename(b) {
  const num = b.number || '0';
  const client = (b.client || 'Cliente').trim().replace(/[/\\?%*:|"<>]/g, '');
  const proj = (b.title || 'Projeto').trim().replace(/[/\\?%*:|"<>]/g, '');
  const prefix = b.status === 'Convertido' ? 'Pedido' : 'Orçamento';
  
  let dateFormatted = '';
  if (b.date) {
    const parts = b.date.split('-');
    if (parts.length === 3) {
      dateFormatted = `${parts[2]}-${parts[1]}-${parts[0]}`;
    } else {
      dateFormatted = b.date;
    }
  } else {
    const now = new Date();
    const d = String(now.getDate()).padStart(2, '0');
    const m = String(now.getMonth() + 1).padStart(2, '0');
    const y = now.getFullYear();
    dateFormatted = `${d}-${m}-${y}`;
  }

  return `${prefix} ${num}_${client}_${proj}_${dateFormatted}.pdf`;
}

async function generateOrcamentoPdfBlob(b) {
  if (!b.number) { b.number = getNextOrcNumber(); scheduleSync(); }
  const filename = getOrcamentoPdfFilename(b);
  const blob = await buildOrcamentoPdfBlob(b);   // orcamento-pdf.js (PDF com texto real)
  return { blob, filename, budget: b };
}

async function downloadOrcamentoPDFDirect(id) {
  const b = budgets.find(x => x.id === id);
  if (!b) return;

  const isMobile = isMobileDevice();
  let previewTab = null;
  if (!isMobile) {
    try {
      previewTab = window.open('', '_blank');
    } catch(e) {}
  }
  showToast('Gerando visualização do PDF...', 'info');

  try {
    const { blob, filename } = await generateOrcamentoPdfBlob(b);
    const isConvertido = (b.status === 'Convertido');
    const docName = isConvertido ? 'Confirmação do Pedido' : 'Proposta Comercial';
    await shareOrOpenPdfBlob(blob, filename, {
      title: filename.replace(/\.pdf$/i, ''),
      text: `Olá! Segue a ${docName} referente ao projeto ${b.title || 'MAVIC'}.`,
      previewTab
    });
  } catch (err) {
    console.error('Erro ao gerar PDF:', err);
    if (previewTab) previewTab.close();
    showToast('Erro ao gerar PDF: ' + (err.message || err), 'error');
  }
}

async function downloadOrcamentoPDFFile(id) {
  const b = budgets.find(x => x.id === id);
  if (!b) return;

  showToast('Baixando PDF...', 'info');
  try {
    const { blob, filename } = await generateOrcamentoPdfBlob(b);
    const blobUrl = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = blobUrl;
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
    setTimeout(() => URL.revokeObjectURL(blobUrl), 10000);
    showToast(`PDF baixado com sucesso! (${filename})`, 'success');
  } catch (err) {
    console.error('Erro ao baixar PDF:', err);
    showToast('Erro ao baixar PDF: ' + (err.message || err), 'error');
  }
}

async function shareOrcamentoPDF(id) {
  const b = budgets.find(x => x.id === id);
  if (!b) return;

  const isConvertido = (b.status === 'Convertido');
  const docName = isConvertido ? 'Confirmação do Pedido' : 'Proposta Comercial';

  showToast('Preparando para compartilhar...', 'info');
  try {
    const { blob, filename } = await generateOrcamentoPdfBlob(b);
    const file = new File([blob], filename, { type: 'application/pdf' });

    if (navigator.canShare && navigator.canShare({ files: [file] })) {
      await navigator.share({
        files: [file],
        title: filename.replace('.pdf', ''),
        text: `Olá! Segue a ${docName} referente ao projeto ${b.title || 'MAVIC'}.`
      });
      showToast(`${isConvertido ? 'Pedido' : 'Orçamento'} compartilhado com sucesso!`, 'success');
    } else {
      const blobUrl = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = blobUrl;
      a.download = filename;
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      setTimeout(() => URL.revokeObjectURL(blobUrl), 10000);
      
      showToast('PDF baixado! Abrindo WhatsApp...', 'success');
      setTimeout(() => sendOrcamentoWhatsApp(b.id), 600);
    }
  } catch (err) {
    if (err.name !== 'AbortError') {
      console.error('Erro ao compartilhar PDF:', err);
      showToast('Erro ao compartilhar PDF: ' + (err.message || err), 'error');
    }
  }
}

function downloadOrcamentoPDFModal() {
  const id = parseInt(document.getElementById('orcId').value);
  if (id) downloadOrcamentoPDFDirect(id);
}

function downloadOrcamentoPDFFileModal() {
  const id = parseInt(document.getElementById('orcId').value);
  if (id) downloadOrcamentoPDFFile(id);
}

function shareOrcamentoPDFModal() {
  const id = parseInt(document.getElementById('orcId').value);
  if (id) shareOrcamentoPDF(id);
}

function saveOrcamentoAndDownloadPdf() {
  const savedId = saveOrcamento();
  if (savedId) downloadOrcamentoPDFDirect(savedId);
}

function saveOrcamentoAndDownloadFile() {
  const savedId = saveOrcamento();
  if (savedId) downloadOrcamentoPDFFile(savedId);
}

function saveOrcamentoAndShare() {
  const savedId = saveOrcamento();
  if (savedId) shareOrcamentoPDF(savedId);
}

function updateClientFilter(){
  const clList = Array.isArray(clients) ? clients : [];
  const clientNames = new Set(clList.map(c => c?.name).filter(Boolean));
  (budgets || []).forEach(b => {
    if (b && b.client) clientNames.add(b.client);
  });
  const sortedNames = Array.from(clientNames).sort((a, b) => a.localeCompare(b, 'pt-BR'));
  const list = sortedNames.map(name => `<option value="${name}">${name}</option>`).join('');
  const oSel = document.getElementById('fOrcClient');
  if (oSel) {
    const oCur = oSel.value;
    oSel.innerHTML = '<option value="">Todos os Clientes</option>' + list;
    if (oCur && sortedNames.includes(oCur)) oSel.value = oCur;
  }
}

function updateYearFilter() {
  const ySel = document.getElementById('fOrcYear');
  if (!ySel) return;
  const cur = ySel.value;
  const years = new Set();
  const currentYear = new Date().getFullYear();
  years.add(String(currentYear));
  years.add(String(currentYear - 1));
  years.add(String(currentYear - 2));

  (budgets || []).forEach(b => {
    if (b?.date) {
      const y = String(b.date).substring(0, 4);
      if (/^\d{4}$/.test(y)) years.add(y);
    }
  });

  const sortedYears = Array.from(years).sort((a, b) => b.localeCompare(a));
  ySel.innerHTML = '<option value="">Todos os Anos</option>' + sortedYears.map(y => `<option value="${y}" ${y === cur ? 'selected' : ''}>${y}</option>`).join('');
}

// ══════════════════════════════════════════
//  ANEXOS & FOTOS DO ORÇAMENTO
// ══════════════════════════════════════════
function formatFileSize(bytes) {
  if (!bytes || bytes === 0) return '0 B';
  const k = 1024;
  const sizes = ['B', 'KB', 'MB', 'GB'];
  const i = Math.floor(Math.log(bytes) / Math.log(k));
  return parseFloat((bytes / Math.pow(k, i)).toFixed(1)) + ' ' + sizes[i];
}

function getFileIconClass(filename, type) {
  const ext = (filename || '').split('.').pop().toLowerCase();
  if (['jpg', 'jpeg', 'png', 'webp', 'gif', 'svg'].includes(ext) || (type && type.startsWith('image/'))) {
    return 'bi-file-earmark-image';
  }
  if (ext === 'pdf' || type === 'application/pdf') return 'bi-file-earmark-pdf';
  if (['doc', 'docx'].includes(ext)) return 'bi-file-earmark-word';
  if (['xls', 'xlsx'].includes(ext)) return 'bi-file-earmark-excel';
  if (['dwg', 'dxf', 'skp', 'rvt', 'ifc', '3ds', 'obj', 'blend'].includes(ext)) return 'bi-boxes';
  if (['zip', 'rar', '7z'].includes(ext)) return 'bi-file-earmark-zip';
  return 'bi-file-earmark-text';
}

function compressOrcImage(file, maxDimension = 1200, quality = 0.82) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = (e) => {
      const img = new Image();
      img.onload = () => {
        let { width, height } = img;
        if (width > maxDimension || height > maxDimension) {
          if (width > height) {
            height = Math.round((height * maxDimension) / width);
            width = maxDimension;
          } else {
            width = Math.round((width * maxDimension) / height);
            height = maxDimension;
          }
        }
        const canvas = document.createElement('canvas');
        canvas.width = width;
        canvas.height = height;
        const ctx = canvas.getContext('2d');
        ctx.drawImage(img, 0, 0, width, height);
        const dataUrl = canvas.toDataURL('image/jpeg', quality);
        resolve(dataUrl);
      };
      img.onerror = () => resolve(e.target.result);
      img.src = e.target.result;
    };
    reader.onerror = reject;
    reader.readAsDataURL(file);
  });
}

async function handleOrcFilesSelected(files) {
  if (!files || !files.length) return;
  
  showToast(`Enviando ${files.length} arquivo(s) para a nuvem...`, 'info');
  
  let successCount = 0;
  for (let i = 0; i < files.length; i++) {
    const file = files[i];
    const isImg = file.type ? file.type.startsWith('image/') : /\.(jpg|jpeg|png|webp|gif)$/i.test(file.name);
    
    try {
      let fileUrl = '';
      if (typeof uploadToSupabaseStorage === 'function') {
        fileUrl = await uploadToSupabaseStorage(file, 'budgets');
      } else {
        fileUrl = isImg ? await compressOrcImage(file, 1200, 0.82) : await new Promise((res, rej) => {
          const r = new FileReader();
          r.onload = () => res(r.result);
          r.onerror = rej;
          r.readAsDataURL(file);
        });
      }
      
      tempOrcAttachments.push({
        id: 'att_' + Date.now() + '_' + Math.floor(Math.random() * 10000),
        name: file.name,
        type: file.type || 'application/octet-stream',
        size: formatFileSize(file.size),
        isImage: isImg,
        url: fileUrl,
        data: fileUrl,
        createdAt: new Date().toISOString()
      });
      successCount++;
    } catch (err) {
      console.error('Erro ao subir arquivo:', err);
      showToast(`Falha ao enviar "${file.name}". Verifique se o bucket "mavic_files" foi criado no Supabase.`, 'error');
    }
  }
  
  renderOrcAttachments();
  if (successCount > 0) {
    showToast(`${successCount} arquivo(s) anexado(s) com sucesso!`, 'success');
  }
  
  const inp = document.getElementById('orcFileInput');
  if (inp) inp.value = '';
}

// Liga/desliga a inclusão da seção de anexos no PDF/impressão do orçamento.
// Os arquivos continuam anexados e visíveis no editor — o que muda é só o que sai no documento final.
function toggleOrcShowAttachments() {
  const chk = document.getElementById('orcShowAttachments');
  tempOrcShowAttachments = chk ? chk.checked : true;
  syncOrcAttachmentsVisibilityUI();
}

function syncOrcAttachmentsVisibilityUI() {
  const chk = document.getElementById('orcShowAttachments');
  if (chk) chk.checked = tempOrcShowAttachments;

  const hasAttachments = Array.isArray(tempOrcAttachments) && tempOrcAttachments.length > 0;
  const includeInOutput = tempOrcShowAttachments && hasAttachments;

  // Classes usadas só pelo @media print (impressão nativa via Ctrl+P / botão Imprimir).
  // A geração de PDF (html2canvas) trata isso separadamente em generateOrcamentoPdfBlob.
  const section = document.getElementById('orcAttachmentsSection');
  if (section) {
    section.classList.toggle('orc-attach-print-off', !includeInOutput);
    section.classList.toggle('orc-attach-print-on', includeInOutput);
  }

  const hint = document.getElementById('orcAttachPdfHint');
  if (hint) hint.style.display = tempOrcShowAttachments ? 'none' : 'flex';
}

function renderOrcAttachments() {
  const grid = document.getElementById('orcAttachmentsGrid');
  const badge = document.getElementById('orcAttachCountBadge');
  if (!grid) return;
  
  if (badge) {
    badge.textContent = `${tempOrcAttachments.length} arquivo${tempOrcAttachments.length === 1 ? '' : 's'}`;
  }

  syncOrcAttachmentsVisibilityUI();

  if (!tempOrcAttachments.length) {
    grid.innerHTML = `
      <div style="grid-column:1/-1;text-align:center;padding:12px;color:var(--text3);font-size:12px;background:var(--surface2);border:1px dashed var(--border);border-radius:8px">
        Nenhum arquivo ou foto anexado ainda.
      </div>
    `;
    return;
  }
  
  grid.innerHTML = tempOrcAttachments.map(att => {
    const iconClass = getFileIconClass(att.name, att.type);
    const fileSrc = att.url || att.data;
    const isImg = att.isImage && fileSrc;
    
    return `
      <div class="orc-attachment-card" data-id="${att.id}">
        <button type="button" class="orc-attach-del-btn no-print" onclick="removeOrcAttachment('${att.id}')" title="Excluir anexo">
          <i class="bi bi-trash3"></i>
        </button>
        <div class="orc-attach-preview-box" onclick="viewOrcAttachment('${att.id}')" title="Clique para visualizar">
          ${isImg 
            ? `<img src="${fileSrc}" alt="${escapeHtml(att.name)}" class="orc-attach-thumb" crossorigin="anonymous">`
            : `<i class="bi ${iconClass} orc-attach-icon"></i>`
          }
        </div>
        <div class="orc-attach-info">
          <span class="orc-attach-name" title="${escapeHtml(att.name)}">${escapeHtml(att.name)}</span>
          <div class="orc-attach-meta">
            <span>${att.size || ''}</span>
            <span style="color:var(--accent);cursor:pointer" onclick="viewOrcAttachment('${att.id}')"><i class="bi bi-eye"></i> Ver</span>
          </div>
        </div>
      </div>
    `;
  }).join('');
}

function removeOrcAttachment(id) {
  tempOrcAttachments = tempOrcAttachments.filter(a => a.id !== id);
  renderOrcAttachments();
  showToast('Anexo removido.', 'info');
}

function viewOrcAttachment(id) {
  const att = tempOrcAttachments.find(a => a.id === id);
  if (!att) return;
  
  const overlay = document.getElementById('orcAttachPreviewOverlay');
  const title = document.getElementById('orcAttachPreviewTitle');
  const icon = document.getElementById('orcAttachPreviewIcon');
  const dlBtn = document.getElementById('orcAttachDownloadBtn');
  const imgEl = document.getElementById('orcAttachPreviewImg');
  const docWrap = document.getElementById('orcAttachDocPreview');
  const docIcon = document.getElementById('orcAttachDocIcon');
  const docName = document.getElementById('orcAttachDocName');
  const docSize = document.getElementById('orcAttachDocSize');
  const docOpenBtn = document.getElementById('orcAttachDocOpenBtn');
  
  if (!overlay) return;
  
  const fileSrc = att.url || att.data;
  title.textContent = att.name;
  dlBtn.href = fileSrc;
  dlBtn.download = att.name;
  if (fileSrc && fileSrc.startsWith('http')) {
    dlBtn.target = '_blank';
  }
  
  if (att.isImage) {
    icon.className = 'bi bi-image';
    imgEl.src = fileSrc;
    imgEl.style.display = 'block';
    docWrap.style.display = 'none';
  } else {
    const iconClass = getFileIconClass(att.name, att.type);
    icon.className = `bi ${iconClass}`;
    imgEl.style.display = 'none';
    docWrap.style.display = 'block';
    docIcon.className = `bi ${iconClass}`;
    docName.textContent = att.name;
    docSize.textContent = att.size || '';
    docOpenBtn.href = fileSrc;
    const isPdfDoc = (att.type && att.type.includes('pdf')) || /\.pdf$/i.test(att.name);
    if (isPdfDoc && typeof openPdfPreview === 'function') {
      docOpenBtn.onclick = (e) => {
        e.preventDefault();
        openPdfPreview(fileSrc, att.name);
      };
      docOpenBtn.removeAttribute('target');
    } else {
      docOpenBtn.onclick = null;
      if (fileSrc && fileSrc.startsWith('http')) {
        docOpenBtn.target = '_blank';
      }
    }
  }
  
  overlay.classList.add('open');
}

function closeOrcAttachPreviewModal() {
  const overlay = document.getElementById('orcAttachPreviewOverlay');
  if (overlay) overlay.classList.remove('open');
}

function setupOrcDropzoneEvents() {
  const dz = document.getElementById('orcDropzone');
  if (!dz) return;
  
  ['dragenter', 'dragover'].forEach(eventName => {
    dz.addEventListener(eventName, (e) => {
      e.preventDefault();
      e.stopPropagation();
      dz.classList.add('dragover');
    }, false);
  });
  
  ['dragleave', 'drop'].forEach(eventName => {
    dz.addEventListener(eventName, (e) => {
      e.preventDefault();
      e.stopPropagation();
      dz.classList.remove('dragover');
    }, false);
  });
  
  dz.addEventListener('drop', (e) => {
    const dt = e.dataTransfer;
    const files = dt ? dt.files : null;
    if (files && files.length) {
      handleOrcFilesSelected(files);
    }
  }, false);
}


// URL da Edge Function — ajuste se o projeto Supabase mudar
const EDGE_FN = 'https://ygwrpwkkriaeqaeuuxan.supabase.co/functions/v1/cliente-data';

let projects=[],clients=[],globalNotices=[],appColumns=[
  {id:'Briefing',icon:'bi-clipboard',color:'#92623a'},
  {id:'Desenvolvimento',icon:'bi-pencil',color:'#ea580c'},
  {id:'Alteração',icon:'bi-arrow-repeat',color:'#d97706'},
  {id:'Revisão',icon:'bi-search',color:'#2563eb'},
  {id:'Concluído',icon:'bi-check-circle',color:'#16a34a',isFinal:true},
  {id:'Finalizado',icon:'bi-folder',color:'#92623a',isFinal:false,hideClient:true}
];
const DEFAULT_COL_COLOR='#92623a';
const DEFAULT_COL_ICON='bi-folder';

function alignClientColumns(cols) {
  let list = Array.isArray(cols) && cols.length ? cols.map(c => ({...c})) : [
    {id:'Briefing',icon:'bi-clipboard',color:'#92623a'},
    {id:'Desenvolvimento',icon:'bi-pencil',color:'#ea580c'},
    {id:'Alteração',icon:'bi-arrow-repeat',color:'#d97706'},
    {id:'Revisão',icon:'bi-search',color:'#2563eb'},
    {id:'Concluído',icon:'bi-check-circle',color:'#16a34a',isFinal:true},
    {id:'Finalizado',icon:'bi-folder',color:'#92623a',isFinal:false,hideClient:true}
  ];
  if (!list.some(c => c.id === 'Alteração')) {
    const revIdx = list.findIndex(c => c.id === 'Revisão');
    const altCol = { id: 'Alteração', icon: 'bi-arrow-repeat', color: '#d97706' };
    if (revIdx !== -1) list.splice(revIdx, 0, altCol);
    else list.push(altCol);
  }
  if (!list.some(c => c.id === 'Finalizado')) {
    list.push({ id: 'Finalizado', icon: 'bi-folder', color: '#92623a', isFinal: false, hideClient: true });
  }
  const orderMap = {
    'Briefing': 10,
    'Desenvolvimento': 20,
    'Alteração': 30,
    'Revisão': 40,
    'Concluído': 50,
    'Finalizado': 60
  };
  return list.sort((a, b) => (orderMap[a.id] || 35) - (orderMap[b.id] || 35));
}

// Mesma lógica do painel admin: coluna final é marcada por isFinal, com
// fallback pro nome "Concluído" pra compatibilidade com configs antigas.
function isFinalColumn(colId){
  const col=appColumns.find(c=>c.id===colId);
  if(!col) return colId==='Concluído';
  return col.isFinal===true || (col.isFinal===undefined && col.id==='Concluído');
}
// Coluna "encerrada": projeto já entregue/pago, some por completo do painel
// do cliente (lista de projetos e totais financeiros).
// Marcado com hideClient, com fallback pro nome "Finalizado".
function isHiddenColumn(colId){
  const col=appColumns.find(c=>c.id===colId);
  if(!col) return colId==='Finalizado';
  return col.hideClient===true || (col.hideClient===undefined && col.id==='Finalizado');
}
let notifications=[],appTheme='light';
let clientName='',clientToken='';
let clientDoc='',clientAddress='',companyName='MAVIC Arquitetura e Engenharia',companyDoc='';
let pixKey='',pixName='',pixBank='';
let portalBudgets=[];   // orçamentos liberados pelo estúdio para aceite online

// Opções de captura usadas por TODOS os PDFs do app.
// scrollX/scrollY zerados são obrigatórios: o html2pdf renderiza o conteúdo dentro
// de um container `position:fixed`, e sem isso o html2canvas soma o scroll da página
// ao recorte, capturando uma área vazia — o PDF sai totalmente em branco sempre que
// a página está rolada (o que é a regra no mobile, onde a lista é longa).
function pdfCanvasOpts(extra) {
  return Object.assign({
    scale: 2,
    useCORS: true,
    logging: false,
    backgroundColor: '#ffffff',
    scrollX: 0,
    scrollY: 0
  }, extra || {});
}

function loadHtml2Pdf() {
  if (window.html2pdf) return Promise.resolve(window.html2pdf);
  return new Promise((resolve, reject) => {
    const existing = document.querySelector('script[src*="html2pdf"]');
    if (existing) {
      existing.addEventListener('load', () => resolve(window.html2pdf));
      existing.addEventListener('error', () => reject(new Error('Erro ao carregar motor de PDF')));
      return;
    }
    const script = document.createElement('script');
    script.src = 'https://cdnjs.cloudflare.com/ajax/libs/html2pdf.js/0.10.1/html2pdf.bundle.min.js';
    script.async = true;
    script.onload = () => resolve(window.html2pdf);
    script.onerror = () => reject(new Error('Não foi possível carregar o motor de PDF. Verifique a conexão com a internet.'));
    document.head.appendChild(script);
  });
}

function isMobileDevice() {
  return /Android|webOS|iPhone|iPad|iPod|BlackBerry|IEMobile|Opera Mini/i.test(navigator.userAgent) ||
         (window.innerWidth <= 768 && ('ontouchstart' in window || navigator.maxTouchPoints > 0));
}

async function shareOrOpenPdfBlob(pdfBlob, filename, { title = '', text = '', previewTab = null } = {}) {
  const isMobile = isMobileDevice();
  const pdfFile = new File([pdfBlob], filename, { type: 'application/pdf' });

  if (isMobile && typeof navigator.share === 'function') {
    let canShareFile = false;
    try {
      canShareFile = typeof navigator.canShare === 'function' && navigator.canShare({ files: [pdfFile] });
    } catch (e) {
      canShareFile = false;
    }

    if (canShareFile) {
      try {
        await navigator.share({
          files: [pdfFile],
          title: title || filename.replace(/\.pdf$/i, ''),
          text: text || title || ''
        });
        showToast('Recibo pronto!', 'success');
        return;
      } catch (err) {
        if (err.name === 'AbortError') return;
        console.warn('Falha no Web Share, aplicando fallback:', err);
      }
    }
  }

  const blobUrl = URL.createObjectURL(pdfBlob);
  if (previewTab && !previewTab.closed) {
    previewTab.location.href = blobUrl;
    showToast('PDF gerado! Confira a pré-visualização na nova aba.', 'success');
  } else if (isMobile) {
    const a = document.createElement('a');
    a.href = blobUrl;
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
    setTimeout(() => URL.revokeObjectURL(blobUrl), 10000);
    showToast('PDF gerado!', 'success');
  } else {
    window.open(blobUrl, '_blank');
    showToast('PDF gerado!', 'success');
  }
}

// Máscara de CPF/CNPJ (cópia autônoma — cliente.js não carrega common.js)
function formatDocMask(v){
  if(!v) return '';
  let d=String(v).replace(/\D/g,'').slice(0,14);
  if(!d) return v;
  if(d.length<=11){
    d=d.replace(/(\d{3})(\d)/,'$1.$2');
    d=d.replace(/(\d{3})(\d)/,'$1.$2');
    d=d.replace(/(\d{3})(\d{1,2})$/,'$1-$2');
  }else{
    d=d.replace(/(\d{2})(\d)/,'$1.$2');
    d=d.replace(/(\d{3})(\d)/,'$1.$2');
    d=d.replace(/(\d{3})(\d)/,'$1/$2');
    d=d.replace(/(\d{4})(\d{1,2})$/,'$1-$2');
  }
  return d;
}
// Tipos de projeto — mesmo padrão-de-fábrica do admin. Se o servidor mandar
// config.projectTypes (edge function atualizada), usa os tipos personalizados
// do usuário; senão cai nesses aqui, sem quebrar nada.
const DEFAULT_PROJECT_TYPES=[
  {id:'Residencial',color:'#2563eb'},
  {id:'Comercial',color:'#7c3aed'},
  {id:'Estrutural',color:'#d97706'},
  {id:'Urbanismo',color:'#0d9488'},
  {id:'Outro',color:'#71717a'}
];
let projectTypes=DEFAULT_PROJECT_TYPES;
function typeColor(typeId){
  const t=projectTypes.find(x=>x.id===typeId);
  return t?t.color:'#71717a';
}
function hexToRgba(hex,alpha){
  const h=(hex||'#71717a').replace('#','');
  const full=h.length===3?h.split('').map(c=>c+c).join(''):h;
  const r=parseInt(full.slice(0,2),16)||113,g=parseInt(full.slice(2,4),16)||113,b=parseInt(full.slice(4,6),16)||113;
  return `rgba(${r},${g},${b},${alpha})`;
}
function typeBg(typeId){ return hexToRgba(typeColor(typeId),0.13); }
function populateTypeFilter(){
  const sel=document.getElementById('fType');
  if(!sel) return;
  sel.innerHTML='<option value="">Todos os Tipos</option>'+projectTypes.map(t=>`<option value="${t.id}">${t.id}</option>`).join('');
}

let pinnedCards=new Set(),expandedFin=new Set();
let openNotifIds = new Set();
const AVATAR_COLORS=['#e07b54','#5b8dd9','#8b5cf6','#059669','#d97706','#db2777','#0891b2','#65a30d','#dc2626','#7c3aed'];
function getClientColor(name){
  if(!name || typeof name !== 'string') return AVATAR_COLORS[0] || '#e07b54';
  let h=0;for(let i=0;i<name.length;i++)h=name.charCodeAt(i)+((h<<5)-h);return AVATAR_COLORS[Math.abs(h)%AVATAR_COLORS.length];
}
function getInitials(name){
  return (name && typeof name === 'string' ? name : '?').trim().split(/\s+/).slice(0,2).map(w=>w[0]||'').join('').toUpperCase() || '?';
}

const params=new URLSearchParams(window.location.search);
clientName=(params.get('nome')||'').trim();
clientToken=(params.get('token')||'').trim();

// O portal NUNCA acessa o banco diretamente: tudo passa pela Edge Function,
// que valida o token no servidor e devolve só os dados deste cliente.
function edgeHeaders(extra){
  const h = Object.assign({}, extra || {});
  if (typeof SB_KEY !== 'undefined' && SB_KEY) { h['apikey'] = SB_KEY; h['Authorization'] = 'Bearer ' + SB_KEY; }
  return h;
}

// ══════════════════════════════════════════
//  LOAD DATA
// ══════════════════════════════════════════
async function loadData(){
  const rIcon = document.getElementById('refreshIcon');
  if(rIcon) rIcon.classList.add('spinning');
  document.getElementById('loading').style.display='flex';
  document.getElementById('errorScreen').classList.add('d-none');
  document.getElementById('boardView').style.display='flex';
  const startTime = Date.now();

  if(!clientName){showError('bi-link-45deg','Link inválido','Nenhum cliente especificado na URL.');if(rIcon)rIcon.classList.remove('spinning');return;}
  document.getElementById('clientLabel').textContent=clientName;
  const lName = document.getElementById('loadingClientName');
  if (lName) lName.textContent = `, ${clientName}`;
  document.getElementById('loadingText').textContent=`Carregando seus projetos…`;

  const wName = document.getElementById('welcomeClientName');
  if (wName) wName.textContent = clientName;
  const wAvatar = document.getElementById('welcomeAvatar');
  if (wAvatar) {
    wAvatar.textContent = getInitials(clientName);
    wAvatar.style.background = hexToRgba(getClientColor(clientName), 0.15);
    wAvatar.style.color = getClientColor(clientName);
  }

  let loaded = false;

  // 1. Carrega pela Edge Function (validação de token no servidor)
  if (!loaded) {
    try{
      const url=`${EDGE_FN}?nome=${encodeURIComponent(clientName)}${clientToken?'&token='+encodeURIComponent(clientToken):''}`;
      const res=await fetch(url,{headers:edgeHeaders()});
      const payload=await res.json().catch(()=>({}));

      if(res.status===401 || res.status===404){
        if(rIcon) rIcon.classList.remove('spinning');
        if(res.status===401) showError('bi-shield-lock','Link inválido ou expirado','Este link de acesso não é mais válido. Peça um novo link ao escritório.');
        else showError('bi-person-x','Cliente não encontrado','Não encontramos projetos para este link. Confira o endereço ou fale com o escritório.');
        return;
      }

      if(res.ok){
        projects      = payload.projects      || [];
        notifications = payload.notifications || [];
        globalNotices = payload.globalNotices || [];
        appColumns    = alignClientColumns(payload.config?.columns);
        if(payload.config?.projectTypes?.length) projectTypes=payload.config.projectTypes;
        applyTheme(payload.config?.theme || localStorage.getItem('mavic_theme') || 'light');

        clientDoc = payload.clientDoc || '';
        clientAddress = payload.clientAddress || '';
        companyName = payload.config?.companyName || 'MAVIC Arquitetura e Engenharia';
        companyDoc = payload.config?.companyDoc || '';
        pixKey = payload.config?.pixKey || '';
        pixName = payload.config?.pixName || '';
        pixBank = payload.config?.pixBank || '';
        portalBudgets = Array.isArray(payload.budgets) ? payload.budgets : [];
        loaded = true;
      }
    }catch(e){
      console.warn('Edge Function indisponível:', e);
    }
  }

  // 2. Fallback de cache local (sem conexão)
  if (!loaded) {
    projects      = JSON.parse(localStorage.getItem('mavic_projects_'+clientName)||'[]');
    notifications = JSON.parse(localStorage.getItem('mavic_notifications_'+clientName)||'[]');
    globalNotices = JSON.parse(localStorage.getItem('mavic_global_notices')||'[]');
    const cfg=JSON.parse(localStorage.getItem('mavic_config')||'{}');
    appColumns    = alignClientColumns(cfg.columns);
    if(cfg.projectTypes?.length) projectTypes=cfg.projectTypes;
  }

  populateTypeFilter();

  // Garante 1.2s de animação suave de boas-vindas
  const elapsed = Date.now() - startTime;
  const minWait = 1200;
  if (elapsed < minWait) {
    await new Promise(r => setTimeout(r, minWait - elapsed));
  }

  document.getElementById('loading').style.display='none';
  if(rIcon) rIcon.classList.remove('spinning');
  calcFinance();renderNotifications();renderPortalBudgets();renderBoard();
}

// ══════════════════════════════════════════
//  WRITE & SYNC — sincroniza alterações do cliente
// ══════════════════════════════════════════
async function postEdgeFn(body){
  try{
    const res = await fetch(EDGE_FN,{
      method:'POST',
      headers:edgeHeaders({'Content-Type':'application/json'}),
      body:JSON.stringify({...body, nome:clientName, token:clientToken})
    });
    return !!(res && res.ok);
  }catch(e){console.warn('Falha ao sincronizar com Edge Function:', e); return false;}
}

// Retorna true se a mudança chegou ao servidor (via Edge Function).
async function syncProjectChangeToServer(updatedProj) {
  let remoteOk = false;

  // 1. Atualiza cache local do cliente
  try {
    localStorage.setItem('mavic_projects_' + clientName, JSON.stringify(projects));
  } catch (e) {}

  // 2. Se o admin estiver no mesmo navegador, atualiza o storage global do admin
  try {
    const rawAll = localStorage.getItem('mavic_projects');
    if (rawAll) {
      let all = JSON.parse(rawAll) || [];
      const idx = all.findIndex(x => x.id === updatedProj.id);
      if (idx >= 0) {
        all[idx] = {
          ...all[idx],
          column: updatedProj.column,
          revisions: updatedProj.revisions !== undefined ? updatedProj.revisions : all[idx].revisions,
          revisionLogs: updatedProj.revisionLogs || all[idx].revisionLogs,
          clientApproved: updatedProj.clientApproved !== undefined ? updatedProj.clientApproved : all[idx].clientApproved,
          clientApprovedAt: updatedProj.clientApprovedAt || all[idx].clientApprovedAt
        };
        localStorage.setItem('mavic_projects', JSON.stringify(all));
        sessionStorage.setItem('mavic_last_local_save', String(Date.now()));
      }
    }
  } catch (e) {
    console.warn('Erro ao atualizar localStorage:', e);
  }

  // 3. Grava no servidor via Edge Function (única via de escrita do portal)
  try {
    const edgeOk = await postEdgeFn({
      action: updatedProj.clientApproved === true ? 'approve_project' : 'request_revision',
      projectId: updatedProj.id,
      notes: updatedProj.notes,
      pins: updatedProj.pins
    });
    if (edgeOk) remoteOk = true;
  } catch (e) {}

  return remoteOk;
}

function showError(icon,title,msg){
  document.getElementById('loading').style.display='none';
  document.getElementById('boardView').style.display='none';
  document.getElementById('notifWrap').classList.add('d-none');
  document.getElementById('errorScreen').classList.remove('d-none');
  document.getElementById('errIcon').className='bi '+icon;
  document.getElementById('errTitle').textContent=title;
  document.getElementById('errMsg').textContent=msg;
}

function showToast(msg,type='success'){
  const wrap=document.getElementById('toastWrap');
  if(!wrap) return;
  const ic={success:'bi-check-circle',warning:'bi-exclamation-circle',error:'bi-x-circle',info:'bi-info-circle'};
  const cl={success:'var(--green)',warning:'var(--yellow)',error:'var(--red)',info:'var(--blue)'};
  const t=document.createElement('div');t.className='toast';
  t.style.cursor = 'pointer';
  t.style.position = 'relative';
  t.style.overflow = 'hidden';
  t.innerHTML=`<i class="bi ${ic[type]||ic.success}" style="color:${cl[type]||cl.success}"></i>
               <span>${msg}</span>
               <div class="toast-progress" style="position:absolute;bottom:0;left:0;height:3px;background:${cl[type]||cl.success};width:100%;transition:width 2.8s linear;"></div>`;
  
  let timer = setTimeout(()=>{
    t.classList.remove('show');
    setTimeout(()=>t.remove(),400);
  }, 2800);

  t.onclick=()=>{
    clearTimeout(timer);
    t.classList.remove('show');
    setTimeout(()=>t.remove(),400);
  };

  t.onmouseenter=()=>{
    clearTimeout(timer);
    const prog = t.querySelector('.toast-progress');
    if (prog) {
      const curWidth = prog.getBoundingClientRect().width;
      prog.style.transition = 'none';
      prog.style.width = curWidth + 'px';
    }
  };

  t.onmouseleave=()=>{
    const prog = t.querySelector('.toast-progress');
    if (prog) {
      prog.style.transition = 'width 2.8s linear';
      prog.style.width = '0%';
    }
    timer = setTimeout(()=>{
      t.classList.remove('show');
      setTimeout(()=>t.remove(),400);
    }, 2800);
  };

  wrap.appendChild(t);
  t.offsetHeight; 
  
  requestAnimationFrame(()=>requestAnimationFrame(()=>{
    t.classList.add('show');
    const prog = t.querySelector('.toast-progress');
    if (prog) {
      prog.style.width = '0%';
    }
  }));
}

function fmt(v){return parseFloat(v||0).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});}
function escapeHtml(str) {
  if (str === null || str === undefined) return '';
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#039;');
}

function calcFinance(){
  let pago=0,rest=0;
  projects.filter(p=>!p.archived&&!isHiddenColumn(p.column)).forEach(p=>{
    const t=parseFloat(p.value||0);const pg=(p.payments||[]).reduce((s,x)=>s+parseFloat(x.amount||0),0);
    pago+=pg;if(t-pg>0)rest+=t-pg;
  });
  const pF=fmt(pago),rF=fmt(rest);
  document.getElementById('totalPago').textContent=pF;
  document.getElementById('totalRest').textContent=rF;
  document.getElementById('totalPagoM').textContent=pF;
  document.getElementById('totalRestM').textContent=rF;
  const fm=document.querySelector('.cw-fin');
  if(fm) fm.classList.toggle('is-quitado', rest<=0.001);
}

function toggleTheme(){appTheme=appTheme==='light'?'dark':'light';applyTheme(appTheme);try{localStorage.setItem('mavic_theme',appTheme);}catch(e){}}
function applyTheme(t){
  document.documentElement.setAttribute('data-theme',t);
  document.documentElement.style.colorScheme=t;
  appTheme=t;
  try{localStorage.setItem('mavic_theme',t);}catch(e){}
  const btn=document.getElementById('themeBtn'),logo=document.getElementById('navLogo');
  if(t==='dark'){btn.innerHTML='<i class="bi bi-sun" style="color:#fbbf24"></i>';}
  else{btn.innerHTML='<i class="bi bi-moon-stars"></i>';}
}

// ══════════════════════════════════════════
//  NOTIFICATIONS & GLOBALS ACCORDION
// ══════════════════════════════════════════
function getNotifDismissed(){return JSON.parse(localStorage.getItem('mavic_notif_read_'+clientName)||'[]');}
function getNotifDeleted(){return JSON.parse(localStorage.getItem('mavic_notif_deleted_'+clientName)||'[]');}

async function confirmNotice(id, type) {
  const key = isNaN(id) ? id : Number(id);
  if (type === 'individual') {
    const d = getNotifDismissed();
    if (!d.includes(key)) d.push(key);
    localStorage.setItem('mavic_notif_read_' + clientName, JSON.stringify(d));
    // Sincronizar com o servidor via Edge Function
    await postEdgeFn({ action: 'mark_read', notifId: key });
    notifications = notifications.map(n => n.id===key ? {...n, read:true} : n);
    renderNotifications();renderBoard();
  } else if (type === 'global') {
    dismissGlobalNotice(key);
  }
}

function deleteNotice(id, type) {
  const key = isNaN(id) ? id : Number(id);
  showConfirm('Excluir este aviso permanentemente do seu painel?', () => {
    const del = getNotifDeleted();
    if (!del.includes(key)) del.push(key);
    localStorage.setItem('mavic_notif_deleted_' + clientName, JSON.stringify(del));
    renderNotifications();
  });
}

// ══════════════════════════════════════════
//  CONFIRM MODAL (substitui o confirm() nativo do navegador)
// ══════════════════════════════════════════
let _confirmCallback = null;
function showConfirm(message, onConfirm, opts = {}) {
  const overlay = document.getElementById('confirmOverlay');
  if (!overlay) { onConfirm(); return; }

  const titleEl = document.getElementById('confirmTitle');
  if (titleEl) titleEl.innerHTML = `<i class="${opts.icon || 'bi bi-question-circle'}"></i> ${opts.title || 'Confirmar ação'}`;

  document.getElementById('confirmMsg').innerHTML = message;

  const cancelBtn = document.getElementById('confirmBtnCancel');
  if (cancelBtn) cancelBtn.textContent = opts.cancelText || 'Cancelar';

  const okBtn = document.getElementById('confirmBtnOk');
  if (okBtn) {
    okBtn.innerHTML = (opts.okIcon ? `<i class="${opts.okIcon}"></i> ` : '') + (opts.okText || 'Confirmar');
    if (opts.danger === false) {
      okBtn.style.background = 'var(--green)';
      okBtn.style.border = '1px solid var(--green)';
      okBtn.style.color = '#fff';
    } else {
      okBtn.style.background = 'var(--red-bg)';
      okBtn.style.border = '1px solid var(--red)';
      okBtn.style.color = 'var(--red)';
    }
  }

  _confirmCallback = onConfirm;
  overlay.classList.remove('d-none');
}
function closeConfirm() {
  document.getElementById('confirmOverlay')?.classList.add('d-none');
  _confirmCallback = null;
}
// Chamado diretamente pelo onclick do botão (o .modal-card usa stopPropagation,
// então um listener delegado no document nunca receberia este clique).
function confirmYes() {
  const cb = _confirmCallback;
  closeConfirm();
  if (cb) cb();
}
document.addEventListener('click', (e) => {
  if (e.target && e.target.closest && e.target.closest('#confirmBtnOk')) confirmYes();
});

async function dismissGlobalNotice(id) {
  const key = isNaN(id) ? id : Number(id);
  localStorage.setItem('mavic_notice_read_' + key, '1');
  await postEdgeFn({ action: 'mark_global_read', noticeId: key });
  renderNotifications();
}

function toggleAccordion(id) {
  const key = isNaN(id) ? id : Number(id);
  if (openNotifIds.has(key)) openNotifIds.delete(key);
  else openNotifIds.add(key);
  renderNotifications();
}

function formatNoticeText(t){
  return t
    .replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;')
    .replace(/\*([^*\n]+)\*/g,'<strong>$1</strong>')
    .replace(/_([^_\n]+)_/g,'<em>$1</em>')
    .replace(/\n/g,'<br>');
}

function renderNotifications(){
  const wrap=document.getElementById('notifWrap');
  const dismissed = getNotifDismissed();
  const deleted   = getNotifDeleted();

  // Notificações individuais
  const myIndiv = notifications
    .filter(n => !deleted.includes(n.id))
    .map(n => ({
      id: n.id, type: 'individual',
      title: n.title || `Aviso do Projeto: ${n.projectName || 'MAVIC'}`,
      message: n.message, projectName: n.projectName, createdAt: n.createdAt,
      read: dismissed.includes(n.id) || !!n.read
    }));

  // Avisos globais ativos (já filtrados pelo servidor)
  const myGlobals = globalNotices
    .filter(gn => !deleted.includes(gn.id))
    .map(gn => ({
      id: gn.id, type: 'global',
      title: gn.title || 'Aviso Geral MAVIC',
      message: gn.message, projectName: null, createdAt: gn.createdAt,
      read: !!localStorage.getItem('mavic_notice_read_' + gn.id)
    }));

  const allNotices = [...myIndiv, ...myGlobals].sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));

  if(!allNotices.length){wrap.classList.add('d-none');return;}
  wrap.classList.remove('d-none');

  const unreadCount = allNotices.filter(n => !n.read).length;

  let html = `<div class="notif-title">
    <i class="bi bi-bell"></i> Central de Avisos
    ${unreadCount > 0 ? `<span style="background:var(--accent);color:#fff;padding:1px 7px;border-radius:20px;font-size:11px;margin-left:6px">${unreadCount} novo(s)</span>` : ''}
  </div>`;

  html += allNotices.map(n => {
    const dt = new Date(n.createdAt).toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });
    const isUnread   = !n.read;
    const borderClass = isUnread ? (n.type === 'global' ? 'notif-global-unread' : 'notif-unread') : 'notif-read';
    const isOpen      = openNotifIds.has(n.id);

    return `<div class="notif-accordion ${borderClass} ${isOpen ? 'open' : ''}">
      <div class="notif-header" onclick="toggleAccordion('${n.id}')">
        <div class="notif-header-title">
          <i class="bi ${n.type === 'global' ? 'bi-megaphone' : 'bi-folder'}" style="color:${isUnread ? (n.type === 'global' ? 'var(--yellow)' : 'var(--green)') : 'var(--text3)'}"></i>
          <span>${n.title}</span>
          ${isUnread ? `<span class="badge ${n.type==='global' ? 'b-urg' : 'b-baixa'}" style="font-size:9px;padding:1px 5px">Novo</span>` : ''}
        </div>
        <i class="bi bi-chevron-down notif-header-arrow"></i>
      </div>
      <div class="notif-content">
        <div class="notif-msg" style="font-size:13px;line-height:1.6;color:var(--text)">${formatNoticeText(n.message)}</div>
        <div style="display:flex;justify-content:space-between;align-items:center;margin-top:10px;padding-top:8px;border-top:1px dashed var(--border);flex-wrap:wrap;gap:8px">
          <span style="font-size:11px;color:var(--text3)">
            <i class="bi bi-calendar3"></i> ${dt}${n.projectName ? ` &middot; <i class="bi bi-folder2"></i> ${n.projectName}` : ''}
          </span>
          <div style="display:flex;align-items:center;gap:6px">
            ${isUnread ? `
              <button onclick="confirmNotice('${n.id}', '${n.type}')" style="background:var(--green-bg);border:1px solid var(--green);color:var(--green);border-radius:6px;padding:3px 9px;font-size:11px;font-weight:600;cursor:pointer;display:flex;align-items:center;gap:4px">
                <i class="bi bi-check2"></i> Confirmar leitura
              </button>
            ` : `
              <span style="font-size:11px;color:var(--text3);font-weight:500;margin-right:6px"><i class="bi bi-check2-all"></i> Lido</span>
            `}
            <button onclick="deleteNotice('${n.id}', '${n.type}')" style="background:var(--red-bg);border:1px solid var(--red);color:var(--red);border-radius:6px;padding:3px 9px;font-size:11px;font-weight:600;cursor:pointer;display:flex;align-items:center;gap:4px" title="Excluir aviso do painel">
              <i class="bi bi-trash3"></i> Excluir
            </button>
          </div>
        </div>
      </div>
    </div>`;
  }).join('');

  document.getElementById('notifBanner').innerHTML = html;
}

// ══════════════════════════════════════════
//  BOARD
// ══════════════════════════════════════════
function renderBoard(){
  const board=document.getElementById('board');board.innerHTML='';
  const srch=document.getElementById('srch').value.toLowerCase().trim();
  const fType=document.getElementById('fType').value;
  const myProjs=projects.filter(p=>!p.archived&&!isHiddenColumn(p.column)
    &&(!fType||p.type===fType)
    &&(!srch||p.name?.toLowerCase().includes(srch)));
  
  document.getElementById('boardCount').textContent=`${myProjs.length} projeto${myProjs.length!==1?'s':''}`;
  
  // Atualiza barra de progresso global
  const progWrap = document.getElementById('clientGlobalProgress');
  const progBar = document.getElementById('clientGlobalProgressBar');
  const progLbl = document.getElementById('clientGlobalProgressLabel');
  if (progWrap && progBar && progLbl) {
    if (myProjs.length > 0) {
      const visibleCols = appColumns.filter(c => !isHiddenColumn(c.id));
      const maxColIdx = Math.max(1, visibleCols.length - 1);
      const totalPossible = myProjs.length * maxColIdx;
      let totalCompleted = 0;
      
      myProjs.forEach(p => {
        const cIdx = visibleCols.findIndex(c => c.id === p.column);
        if (cIdx >= 0) {
          totalCompleted += cIdx;
        }
      });

      const globalPct = Math.min(100, Math.round((totalCompleted / totalPossible) * 100));
      progWrap.style.display = 'flex';
      progBar.style.width = `${globalPct}%`;
      progLbl.textContent = `${globalPct}% concluído`;
    } else {
      progWrap.style.display = 'none';
    }
  }

  if(!myProjs.length){
    board.innerHTML='<div class="empty-state" style="padding:40px;text-align:center;width:100%"><i class="bi bi-folder-x" style="font-size:48px;color:var(--text3)"></i><p style="margin-top:10px;color:var(--text2)">Nenhum projeto encontrado</p></div>';
    return;
  }
  
  board.innerHTML=myProjs.map((p,i)=>createCardHTML(p,i)).join('');
}

// ══════════════════════════════════════════
//  CARD HTML
// ══════════════════════════════════════════
function createCardHTML(p, cardIdx=0){
  const pays=p.payments||[];
  const total=parseFloat(p.value||0);
  const paid=pays.reduce((s,x)=>s+parseFloat(x.amount||0),0);
  const rest=Math.max(0,total-paid);
  const paidPct=total>0?Math.min(100,Math.round(paid/total*100)):0;
  const isFinal=isFinalColumn(p.column);
  const dl=p.date?new Date(p.date+'T12:00:00'):null;
  const diff=dl?Math.ceil((dl-new Date().setHours(0,0,0,0))/86400000):null;

  // Prazo: projeto concluído nunca aparece como "Atrasado"
  let dueHtml='';
  if(dl){
    const dStr=dl.toLocaleDateString('pt-BR',{day:'2-digit',month:'short'}).replace('.','');
    if(isFinal) dueHtml=`<span class="pc-due ok"><i class="bi bi-check2"></i> Entregue</span>`;
    else if(diff<0) dueHtml=`<span class="pc-due late"><i class="bi bi-calendar-x"></i> ${dStr} · atrasado</span>`;
    else if(diff===0) dueHtml=`<span class="pc-due soon"><i class="bi bi-calendar-event"></i> Entrega hoje</span>`;
    else if(diff<=7) dueHtml=`<span class="pc-due soon"><i class="bi bi-calendar-event"></i> ${dStr} · em ${diff} dia${diff>1?'s':''}</span>`;
    else dueHtml=`<span class="pc-due"><i class="bi bi-calendar3"></i> ${dStr}</span>`;
  }

  const subs=p.subtasks||[];
  const subDone=subs.filter(s=>s.done).length;
  const subPct=subs.length?Math.round((subDone/subs.length)*100):0;
  const activeSubs = subs.filter(s => s.current && !s.done);
  const currSubs = activeSubs.length ? activeSubs : (subs.find(s => !s.done) ? [subs.find(s => !s.done)] : []);
  const isCurrent = (sId) => currSubs.some(cs => cs.id === sId);

  // Etapas: barra segmentada + etapa atual e próxima por extenso
  const visibleCols = appColumns.filter(c => !isHiddenColumn(c.id));
  const currentIdx = Math.max(0, visibleCols.findIndex(c => c.id === p.column));
  const curCol = visibleCols[currentIdx] || {id:p.column};
  const nextCol = visibleCols[currentIdx+1];
  const segs = visibleCols.map((col, idx) =>
    `<span class="pc-seg ${idx<currentIdx?'done':idx===currentIdx?'now':''}" title="${escapeHtml(col.id)}"></span>`).join('');
  const stageHtml = `<div class="pc-stage">
    <div class="pc-stage-top">
      <span class="pc-label">Etapa ${currentIdx+1} de ${visibleCols.length||1}</span>
      ${nextCol && !isFinal ? `<span class="pc-next">Próxima: ${escapeHtml(nextCol.id)}</span>` : ''}
    </div>
    <div class="pc-stage-name"><i class="bi ${isFinal?'bi-check-circle-fill':(curCol.icon||DEFAULT_COL_ICON)}"></i> ${escapeHtml(p.column||'')}</div>
    <div class="pc-segs" role="img" aria-label="Etapa ${currentIdx+1} de ${visibleCols.length}">${segs}</div>
    ${currSubs.length && !isFinal ? `<div class="pc-now"><span class="pc-now-dot"></span><span><strong>Trabalhando em:</strong> ${currSubs.map(cs=>escapeHtml(cs.text)).join(', ')}</span></div>` : ''}
  </div>`;

  // Financeiro: três números + barra de quitação
  const isExp=expandedFin.has(p.id);
  let finHtml='';
  if(total>0){
    const hRows=pays.length?pays.map(pg=>`<div class="pc-pay"><span><i class="bi bi-calendar3"></i> ${pg.date?new Date(pg.date+'T12:00:00').toLocaleDateString('pt-BR'):'—'} · ${escapeHtml(pg.method||'Pix')}</span><strong>+${fmt(pg.amount)}</strong></div>`).join(''):'<div class="pc-pay empty">Nenhum pagamento registrado</div>';
    finHtml=`<section class="pc-sec pc-fin">
      <div class="pc-sec-hdr"><span class="pc-label">Financeiro</span>${rest<=0?'<span class="pc-chip ok"><i class="bi bi-check2"></i> Quitado</span>':paid>0?'<span class="pc-chip warn">Parcial</span>':'<span class="pc-chip due">Pendente</span>'}</div>
      <div class="pc-stats">
        <div><span>Contrato</span><strong>${fmt(total)}</strong></div>
        <div><span>Pago</span><strong class="g">${fmt(paid)}</strong></div>
        <div><span>Saldo</span><strong class="${rest>0?'r':'m'}">${fmt(rest)}</strong></div>
      </div>
      <div class="pc-bar"><span style="width:${paidPct}%"></span></div>
      ${rest>0?`<button class="pc-btn primary" onclick="openPixModal('${(p.name||'').replace(/\\/g,'\\\\').replace(/'/g, "\\'")}', ${rest});event.stopPropagation()"><i class="bi bi-qr-code"></i> Pagar ${fmt(rest)} via Pix</button>`:''}
      <button class="pc-link" onclick="toggleFin(${p.id});event.stopPropagation()" aria-expanded="${isExp}">
        <i class="bi bi-clock-history"></i> ${pays.length} pagamento${pays.length!==1?'s':''} <i class="bi bi-chevron-${isExp?'up':'down'}"></i>
      </button>
      <div class="pc-pays ${isExp?'':'d-none'}">${hRows}</div>
    </section>`;
  }

  // Serviços contratados
  const prods=p.products||[];
  const prodsHtml=prods.length?`<section class="pc-sec">
    <div class="pc-sec-hdr"><span class="pc-label">Serviços contratados</span></div>
    ${prods.map(pd=>`<div class="pc-row"><span>${escapeHtml(pd.name)}</span><strong>${fmt(pd.price)}</strong></div>`).join('')}
  </section>`:'';

  // Checklist de andamento
  const checkHtml=subs.length?`<section class="pc-sec">
    <div class="pc-sec-hdr"><span class="pc-label">Andamento</span><span class="pc-count">${subDone}/${subs.length}</span></div>
    <div class="pc-bar thin"><span style="width:${subPct}%"></span></div>
    <ul class="pc-checks">
      ${subs.map(s=>`<li class="${s.done?'done':''} ${isCurrent(s.id)&&!s.done?'now':''}"><i class="bi ${s.done?'bi-check-circle-fill':isCurrent(s.id)?'bi-play-circle-fill':'bi-circle'}"></i><span>${escapeHtml(s.text)}</span></li>`).join('')}
    </ul>
  </section>`:'';

  const noteHtml=p.note?`<section class="pc-sec"><div class="pc-sec-hdr"><span class="pc-label">Observações</span></div><p class="pc-note">${escapeHtml(p.note)}</p></section>`:'';
  const driveHtml=p.driveLink?`<a href="${escapeHtml(p.driveLink)}" target="_blank" rel="noopener" class="pc-btn ghost"><i class="bi bi-folder2-open"></i> Abrir pasta de arquivos</a>`:'';

  // Notificações não lidas para este projeto
  const dismissed=getNotifDismissed();
  const unreadNotifs=notifications.filter(n=>n.projectName===p.name&&!dismissed.includes(n.id)&&!n.read);
  const hasBell=unreadNotifs.length>0;

  // Bloco de Arquivos & Renders de Revisão
  const revFiles = Array.isArray(p.reviewFiles) ? p.reviewFiles : [];
  let reviewGalleryHtml = '';
  if (revFiles.length > 0 || p.reviewNotes) {
    const filesHtml = revFiles.map((f, fIdx) => {
      const isImg = (f.type && f.type.startsWith('image/')) || /\.(png|jpe?g|webp|gif)$/i.test(f.name);
      const isPdf = (f.type && f.type.includes('pdf')) || /\.pdf$/i.test(f.name);
      const prevUrl = f.previewUrl || f.originalUrl || f.url || '';
      const origUrl = f.originalUrl || f.url || prevUrl;
      const sizeText = formatFileSize(f.size);

      if (isImg) {
        return `
          <div class="client-review-item" onclick="openReviewLightbox(${p.id}, ${fIdx})">
            <div class="client-review-thumb-wrap">
              <img src="${prevUrl}" loading="lazy" class="client-review-img" alt="${escapeHtml(f.name)}" onerror="this.onerror=null;this.src='${origUrl}'">
              <div class="client-review-overlay">
                <span class="client-review-zoom-btn" title="Ampliar e Ver Detalhes"><i class="bi bi-arrows-fullscreen"></i></span>
              </div>
            </div>
            <div class="client-review-meta">
              <div class="client-review-name" title="${escapeHtml(f.name)}">${escapeHtml(f.name)}</div>
              <div class="client-review-sub">
                <span class="client-review-badge">RENDER</span>
                <span>${sizeText}</span>
                <button type="button" class="client-review-dl-btn" onclick="downloadReviewFile(${p.id}, ${fIdx}, this);event.stopPropagation()" title="Baixar em Alta Resolução">
                  <i class="bi bi-download"></i>
                </button>
              </div>
            </div>
          </div>
        `;
      } else {
        return `
          <div class="client-review-item client-review-doc" onclick="${isPdf ? `openPdfPreview('${origUrl}', '${escapeHtml(f.name)}')` : `window.open('${origUrl}', '_blank')`}">
            <div class="client-review-doc-icon ${isPdf ? 'pdf' : ''}">
              <i class="bi ${isPdf ? 'bi-file-earmark-pdf' : 'bi-file-earmark-text'}"></i>
            </div>
            <div class="client-review-meta">
              <div class="client-review-name" title="${escapeHtml(f.name)}">${escapeHtml(f.name)}</div>
              <div class="client-review-sub">
                <span class="client-review-badge ${isPdf ? 'pdf' : ''}">${isPdf ? 'PDF' : 'ARQUIVO'}</span>
                <span>${sizeText}</span>
                <div style="display:flex;align-items:center;gap:4px">
                  ${isPdf ? `<button type="button" class="client-review-dl-btn" onclick="openPdfPreview('${origUrl}', '${escapeHtml(f.name)}');event.stopPropagation()" title="Visualizar PDF"><i class="bi bi-eye"></i></button>` : ''}
                  <button type="button" class="client-review-dl-btn" onclick="downloadReviewFile(${p.id}, ${fIdx}, this);event.stopPropagation()" title="Baixar Arquivo">
                    <i class="bi bi-download"></i>
                  </button>
                </div>
              </div>
            </div>
          </div>
        `;
      }
    }).join('');

    const notesHtml = p.reviewNotes ? `
      <div class="client-review-notes-box">
        <i class="bi bi-chat-quote" style="color:var(--accent);font-size:16px;flex-shrink:0;margin-top:1px"></i>
        <div style="flex:1">
          <div style="font-size:11px;font-weight:700;text-transform:uppercase;color:var(--text3);letter-spacing:.3px">Orientações do Escritório</div>
          <div style="font-size:12.5px;color:var(--text);margin-top:2px;line-height:1.4">${escapeHtml(p.reviewNotes)}</div>
        </div>
      </div>
    ` : '';

    const downloadAllBtn = revFiles.length > 1 ? `
      <button type="button" class="btn btn-ghost btn-xs client-dl-all-btn" onclick="downloadAllProjectFiles(${p.id});event.stopPropagation()">
        <i class="bi bi-cloud-arrow-down"></i> Baixar Todos (${revFiles.length})
      </button>
    ` : '';

    reviewGalleryHtml = `
      <div class="client-review-gallery-wrap">
        <div class="client-review-gallery-hdr">
          <div style="font-size:12px;font-weight:700;color:var(--text);display:flex;align-items:center;gap:6px">
            <i class="bi bi-images" style="color:var(--accent)"></i> Arquivos para Avaliação <span class="badge" style="background:var(--surface2);color:var(--text2);font-size:10px">${revFiles.length}</span>
          </div>
          ${downloadAllBtn}
        </div>
        ${notesHtml}
        ${revFiles.length > 0 ? `<div class="client-review-grid">${filesHtml}</div>` : ''}
      </div>
    `;
  }

  // Aprovação pelo cliente (etapa Revisão)
  const isInReview = (p.column === 'Revisão');
  const approvalBannerHtml = isInReview ? `<section class="pc-approve">
      <div class="pc-approve-hdr">
        <span class="pc-approve-ic"><i class="bi bi-bell-fill"></i></span>
        <div>
          <div class="pc-approve-title">Aguardando sua aprovação</div>
          <div class="pc-approve-sub">Veja as imagens e arquivos abaixo e confirme se está tudo certo.</div>
        </div>
      </div>
      ${reviewGalleryHtml}
      <div class="pc-approve-actions">
        <button type="button" class="pc-btn approve" onclick="clientApproveProject(${p.id})"><i class="bi bi-check-circle-fill"></i> Aprovar projeto</button>
        <button type="button" class="pc-btn ghost" onclick="clientRequestRevision(${p.id})"><i class="bi bi-arrow-counterclockwise"></i> Pedir ajustes</button>
      </div>
    </section>` : '';

  const typeCol=typeColor(p.type);
  return `<article class="pcard ${isFinal?'is-final':''} ${isInReview?'is-review':''}" data-id="${p.id}" style="--i:${Math.min(cardIdx,8)};--type-color:${typeCol}">
    ${p.image?`<div class="pc-cover"><img src="${escapeHtml(p.image)}" alt="" loading="lazy" onerror="this.parentNode.remove()"></div>`:''}
    <header class="pc-head">
      <div class="pc-meta">
        <span class="pc-type"><span class="pc-type-dot"></span>${escapeHtml(p.type||'Projeto')}</span>
        ${dueHtml}
      </div>
      <div class="pc-title-row">
        <h2 class="pc-name">${escapeHtml(p.name||'')}</h2>
        ${hasBell?`<button class="pc-bell" onclick="scrollToNotif(event,'${(p.name||'').replace(/\\/g,'\\\\').replace(/'/g, "\\'")}')" title="${unreadNotifs.length} aviso${unreadNotifs.length>1?'s':''} não lido${unreadNotifs.length>1?'s':''}" aria-label="Ver avisos"><i class="bi bi-bell-fill"></i><span>${unreadNotifs.length}</span></button>`:''}
      </div>
    </header>
    ${stageHtml}
    ${approvalBannerHtml}
    ${!isInReview && reviewGalleryHtml ? `<section class="pc-sec">${reviewGalleryHtml}</section>` : ''}
    ${finHtml}
    ${checkHtml}
    ${prodsHtml}
    ${noteHtml}
    ${driveHtml?`<footer class="pc-foot">${driveHtml}</footer>`:''}
  </article>`;
}

function clientApproveProject(projId) {
  const p = projects.find(x => x.id === projId);
  if (!p) return;

  showConfirm(
    `Deseja confirmar a <strong>aprovação final</strong> do projeto "<strong>${escapeHtml(p.name)}</strong>"?`,
    async () => {
      p.column = 'Concluído';
      p.clientApproved = true;
      p.clientApprovedAt = new Date().toISOString();

      renderBoard();
      calcFinance();
      showToast('🎉 Projeto aprovado com sucesso! Muito obrigado!', 'success');

      const ok = await syncProjectChangeToServer({
        id: p.id,
        column: 'Concluído',
        clientApproved: true,
        clientApprovedAt: p.clientApprovedAt
      });
      if (!ok) {
        showToast('Não conseguimos confirmar a aprovação no servidor. Verifique sua conexão ou avise o escritório.', 'warning');
      }
    },
    {
      title: 'Aprovar Projeto',
      icon: 'bi bi-check-circle-fill',
      okText: 'Sim, aprovar',
      okIcon: 'bi bi-check-lg',
      danger: false
    }
  );
}

let currentRevPins = [];
let currentRevRenderFiles = [];
let currentActiveRenderIdx = 0;

function clientRequestRevision(projId) {
  const p = projects.find(x => x.id === projId);
  if (!p) return;

  const targetCol = getRevisionTargetColumn();
  const targetColEl = document.getElementById('revReqTargetCol');
  if (targetColEl) targetColEl.textContent = targetCol;

  document.getElementById('revReqProjId').value = String(projId);
  document.getElementById('revReqNotes').value = '';
  currentRevPins = [];

  // Filtra imagens para marcação de pinos
  currentRevRenderFiles = (p.reviewFiles || []).filter(f => (f.type && f.type.startsWith('image/')) || /\.(png|jpe?g|webp|gif)$/i.test(f.name));
  const pinSection = document.getElementById('revReqPinSection');
  
  if (currentRevRenderFiles.length > 0) {
    if (pinSection) pinSection.style.display = 'flex';
    currentActiveRenderIdx = 0;
    renderRevReqRenderSelector();
    loadRevReqCanvasImage();
    renderRevReqPins();
  } else {
    if (pinSection) pinSection.style.display = 'none';
  }

  document.getElementById('revisionRequestModal').classList.remove('d-none');
  setTimeout(() => document.getElementById('revReqNotes')?.focus(), 100);
}

function renderRevReqRenderSelector() {
  const strip = document.getElementById('revReqRendersList');
  if (!strip) return;
  strip.innerHTML = currentRevRenderFiles.map((f, idx) => {
    const isActive = idx === currentActiveRenderIdx;
    const url = f.previewUrl || f.originalUrl || f.url;
    const pinCount = currentRevPins.filter(p => p.fileId === f.id || p.fileName === f.name).length;
    return `
      <button type="button" class="rev-req-render-chip ${isActive ? 'active' : ''}" onclick="selectRevReqRender(${idx})">
        <img src="${url}" alt="">
        <span class="chip-name">${escapeHtml(f.name)}</span>
        ${pinCount > 0 ? `<span class="pin-badge">${pinCount}</span>` : ''}
      </button>
    `;
  }).join('');
}

function selectRevReqRender(idx) {
  if (idx < 0 || idx >= currentRevRenderFiles.length) return;
  currentActiveRenderIdx = idx;
  renderRevReqRenderSelector();
  loadRevReqCanvasImage();
  renderRevReqPins();
}

function loadRevReqCanvasImage() {
  const f = currentRevRenderFiles[currentActiveRenderIdx];
  const img = document.getElementById('revReqCanvasImg');
  if (img && f) {
    img.src = f.previewUrl || f.originalUrl || f.url;
  }
}

function handlePinLayerClick(event) {
  const f = currentRevRenderFiles[currentActiveRenderIdx];
  if (!f) return;

  const rect = event.currentTarget.getBoundingClientRect();
  if (rect.width <= 0 || rect.height <= 0) return;

  const xPct = Math.max(1, Math.min(99, ((event.clientX - rect.left) / rect.width) * 100));
  const yPct = Math.max(1, Math.min(99, ((event.clientY - rect.top) / rect.height) * 100));

  const newPin = {
    id: `${Date.now()}_${Math.random().toString(36).substr(2, 4)}`,
    number: currentRevPins.length + 1,
    fileId: f.id,
    fileName: f.name,
    fileUrl: f.previewUrl || f.originalUrl || f.url,
    xPct: parseFloat(xPct.toFixed(1)),
    yPct: parseFloat(yPct.toFixed(1)),
    comment: ''
  };

  currentRevPins.push(newPin);
  renderRevReqRenderSelector();
  renderRevReqPins();

  // Foco no campo do novo pino
  setTimeout(() => {
    const input = document.getElementById(`pinInput_${newPin.id}`);
    if (input) input.focus();
  }, 50);
}

function renderRevReqPins() {
  const currentFile = currentRevRenderFiles[currentActiveRenderIdx];
  const layer = document.getElementById('revReqPinsLayer');
  const list = document.getElementById('revReqPinsList');
  const countBadge = document.getElementById('revReqPinCountBadge');

  if (countBadge) {
    countBadge.textContent = `${currentRevPins.length} ${currentRevPins.length === 1 ? 'marcação' : 'marcações'}`;
  }

  // Renderiza pinos no canvas da imagem ativa
  if (layer && currentFile) {
    const activeFilePins = currentRevPins.filter(p => p.fileId === currentFile.id || p.fileName === currentFile.name);
    layer.innerHTML = activeFilePins.map(p => `
      <div id="canvasPin_${p.id}" class="rev-pin-marker" style="left:${p.xPct}%;top:${p.yPct}%" title="Ponto #${p.number}" onclick="event.stopPropagation()">
        ${p.number}
      </div>
    `).join('');
  }

  // Renderiza lista de anotações
  if (list) {
    if (!currentRevPins.length) {
      list.innerHTML = '';
      return;
    }
    list.innerHTML = currentRevPins.map((p) => `
      <div class="rev-pin-item" onmouseenter="highlightPin('${p.id}')" onmouseleave="unhighlightPin('${p.id}')">
        <span class="rev-pin-num-badge">📍 ${p.number}</span>
        <div style="flex:1;overflow:hidden">
          <div style="font-size:10.5px;color:var(--text3);margin-bottom:2px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${escapeHtml(p.fileName || 'Render')} (${p.xPct}%, ${p.yPct}%)</div>
          <input type="text" id="pinInput_${p.id}" class="inp inp-sm" style="width:100%;font-size:12px;padding:4px 8px" placeholder="Descreva o que ajustar neste ponto..." value="${escapeHtml(p.comment || '')}" oninput="updatePinComment('${p.id}', this.value)">
        </div>
        <button type="button" class="btn-icon btn-sm" onclick="removeRevPin('${p.id}')" title="Excluir marcação" style="color:var(--red)"><i class="bi bi-trash"></i></button>
      </div>
    `).join('');
  }
}

function highlightPin(pinId) {
  const el = document.getElementById(`canvasPin_${pinId}`);
  if (el) el.classList.add('pin-highlighted');
}

function unhighlightPin(pinId) {
  const el = document.getElementById(`canvasPin_${pinId}`);
  if (el) el.classList.remove('pin-highlighted');
}

function updatePinComment(pinId, text) {
  const pin = currentRevPins.find(p => p.id === pinId);
  if (pin) pin.comment = text;
}

function removeRevPin(pinId) {
  currentRevPins = currentRevPins.filter(p => p.id !== pinId);
  currentRevPins.forEach((p, i) => { p.number = i + 1; });
  renderRevReqRenderSelector();
  renderRevReqPins();
}

function closeRevisionRequestModal() {
  document.getElementById('revisionRequestModal').classList.add('d-none');
}

function getRevisionTargetColumn() {
  const cols = (Array.isArray(appColumns) && appColumns.length) ? appColumns.filter(c => !isHiddenColumn(c.id)) : [];
  const altCol = cols.find(c => (c.id || '').toLowerCase().includes('altera'));
  if (altCol) return altCol.id;
  const devCol = cols.find(c => (c.id || '').toLowerCase().includes('desenv'));
  if (devCol) return devCol.id;
  return 'Desenvolvimento';
}

async function submitRevisionRequest() {
  const idStr = document.getElementById('revReqProjId').value;
  const projId = parseInt(idStr);
  const p = projects.find(x => x.id === projId);
  if (!p) return closeRevisionRequestModal();

  let notes = document.getElementById('revReqNotes').value.trim();
  const pinsWithComments = currentRevPins.filter(p => p.comment && p.comment.trim());

  if (!notes && !pinsWithComments.length) {
    showToast('Por favor, descreva os ajustes ou anote nos pontos do render', 'warning');
    document.getElementById('revReqNotes')?.focus();
    return;
  }

  // Se não houver nota geral, gera um resumo a partir dos pinos
  if (!notes && pinsWithComments.length) {
    notes = pinsWithComments.map(p => `• Ponto #${p.number} em "${p.fileName}": ${p.comment}`).join('\n');
  }

  const targetCol = getRevisionTargetColumn();
  p.column = targetCol;
  p.revisions = (p.revisions || 0) + 1;
  p.pendingClientRevision = true;
  p.revisionLogs = p.revisionLogs || [];
  p.revisionLogs.push({
    id: Date.now(),
    timestamp: new Date().toISOString(),
    text: notes,
    pins: currentRevPins,
    author: clientName || 'Cliente'
  });

  closeRevisionRequestModal();
  renderBoard();
  calcFinance();
  showToast(`Solicitação de ajustes enviada com sucesso! O projeto retornou para ${targetCol}.`, 'success');

  const ok = await syncProjectChangeToServer({
    id: p.id,
    column: targetCol,
    revisions: p.revisions,
    revisionLogs: p.revisionLogs,
    notes: notes,
    pins: currentRevPins
  });
  if (!ok) {
    showToast('Não conseguimos confirmar a solicitação no servidor. Verifique sua conexão ou avise o escritório.', 'warning');
  }
}

function scrollToNotif(e,projectName){
  e.stopPropagation();
  const wrap=document.getElementById('notifWrap');
  if(wrap.classList.contains('d-none'))return;
  wrap.scrollIntoView({behavior:'smooth',block:'start'});
  const items=wrap.querySelectorAll('.notif-accordion');
  items.forEach(item=>{
    if((item.textContent||'').includes(projectName)){
      item.style.transition='background .3s';
      item.style.background='var(--yellow-bg)';
      item.style.border='1px solid var(--yellow)';
      setTimeout(()=>{item.style.background='';item.style.border='';},2500);
    }
  });
}

function togglePin(e,id){
  if(e.target.closest('button')||e.target.closest('input'))return;
  const card=e.currentTarget;
  if(pinnedCards.has(id)){pinnedCards.delete(id);card.classList.remove('pinned');}
  else{pinnedCards.add(id);card.classList.add('pinned');}
}
function toggleFin(id){if(expandedFin.has(id))expandedFin.delete(id);else expandedFin.add(id);renderBoard();}

function showFinModal(type){
  const modal = document.getElementById('finModal');
  const title = document.getElementById('finModalTitle');
  const body = document.getElementById('finModalBody');
  
  const myProjs = projects.filter(p => !p.archived && !isHiddenColumn(p.column));
  let filtered = [];
  
  if (type === 'pago') {
    title.textContent = 'Resumo — Projetos Pagos';
    filtered = myProjs.filter(p => {
      const pg = (p.payments || []).reduce((s, x) => s + parseFloat(x.amount || 0), 0);
      return pg > 0;
    });
  } else {
    title.textContent = 'Resumo — Projetos A Pagar';
    filtered = myProjs.filter(p => {
      const t = parseFloat(p.value || 0);
      const pg = (p.payments || []).reduce((s, x) => s + parseFloat(x.amount || 0), 0);
      return (t - pg) > 0;
    });
  }
  
  if (!filtered.length) {
    body.innerHTML = '<div style="padding:20px;text-align:center;color:var(--text3)"><i class="bi bi-cash" style="font-size:32px"></i><p style="margin-top:6px;font-size:13px">Nenhum projeto encontrado</p></div>';
  } else {
    body.innerHTML = filtered.map(p => {
      const pays = p.payments || [];
      const total = parseFloat(p.value || 0);
      const paid = pays.reduce((s, x) => s + parseFloat(x.amount || 0), 0);
      const rest = total - paid;
      
      const restCls = rest <= 0 ? 'b-pago' : (paid > 0 ? 'b-parcial' : 'b-pendente');
      const restLbl = rest <= 0 ? 'Pago' : (paid > 0 ? 'Parcial' : 'Pendente');
      const paysHtml = pays.map(py => `<div class="fin-hist-item"><span>${py.date ? new Date(py.date + 'T12:00:00').toLocaleDateString('pt-BR') : '—'} via ${py.method || 'Pix'}</span><span style="display:flex;align-items:center;gap:6px"><span class="fv">${fmt(py.amount)}</span><button onclick="downloadClientReceiptPDF(${p.id},${py.id});event.stopPropagation()" title="Baixar recibo (PDF)" style="background:none;border:none;cursor:pointer;color:var(--accent);padding:2px;display:inline-flex;align-items:center;font-size:14px"><i class="bi bi-receipt"></i></button></span></div>`).join('');
      
      return `<div>
        <div style="font-weight:700;font-size:14px;color:var(--text);margin-bottom:6px;display:flex;align-items:center;justify-content:space-between">
          <span>${p.name}</span>
          <span class="badge" style="font-size:10px;background:${typeBg(p.type)};color:${typeColor(p.type)}">${p.type}</span>
        </div>
        <div class="fin-blk" style="margin-top:0">
          <div class="fin-sum">
            <div class="fin-row"><span class="lbl">Total do contrato</span><span class="val" style="color:var(--text)">${fmt(total)}</span></div>
            <div class="fin-row"><span class="lbl">Valor pago</span><span class="val" style="color:var(--green)">${fmt(paid)}</span></div>
            <div class="fin-row" style="margin-top:4px;border-top:1px dashed var(--border);padding-top:4px"><span class="lbl">Saldo restante</span><span class="val rest">${fmt(rest)} <span class="badge ${restCls}" style="font-size:9px;padding:1px 5px;margin-left:4px">${restLbl}</span></span></div>
          </div>
          <button class="fin-hist-btn" onclick="toggleFinModal(${p.id})"><i class="bi bi-clock-history"></i> ${pays.length} pagamento${pays.length !== 1 ? 's' : ''}</button>
          <div class="fin-hist-rows d-none" id="finHistModal-${p.id}">
            ${paysHtml || '<div style="padding:6px;text-align:center;font-size:11px;color:var(--text3)">Nenhum pagamento</div>'}
          </div>
        </div>
      </div>`;
    }).join('<div style="height:1px;background:var(--border);margin:15px 0"></div>');

    if (type !== 'pago' && pixKey) {
      body.innerHTML += `
        <div style="margin-top:20px;padding:12px;background:var(--surface2);border:1px solid var(--border);border-radius:10px;display:flex;flex-direction:column;gap:6px">
          <div style="font-weight:700;font-size:13px;color:var(--accent);display:flex;align-items:center;gap:6px"><i class="bi bi-qr-code"></i> Dados para Pagamento PIX</div>
          <div style="font-size:12px;color:var(--text2);display:flex;align-items:center;justify-content:space-between;gap:8px">
            <div><strong>Chave PIX:</strong> <span id="pixKeyVal" style="font-family:monospace;font-weight:600">${pixKey}</span></div>
            <button class="btn btn-ghost btn-sm" onclick="copyPixKey()" style="padding:2px 8px;font-size:11px;border-radius:6px;height:24px"><i class="bi bi-copy"></i> Copiar</button>
          </div>
          ${pixName?`<div style="font-size:12px;color:var(--text2)"><strong>Favorecido:</strong> ${pixName}</div>`:''}
          ${pixBank?`<div style="font-size:12px;color:var(--text2)"><strong>Banco:</strong> ${pixBank}</div>`:''}
        </div>
      `;
    }
  }
  
  modal.classList.remove('d-none');
}

function toggleFinModal(pId) {
  const el = document.getElementById(`finHistModal-${pId}`);
  if (el) {
    if (el.classList.contains('d-none')) {
      el.classList.remove('d-none');
    } else {
      el.classList.add('d-none');
    }
  }
}

function closeFinModal() {
  document.getElementById('finModal').classList.add('d-none');
}

// ══════════════════════════════════════════
//  PIX MODAL & COPIA E COLA
// ══════════════════════════════════════════
function openPixModal(projName = '', amount = 0) {
  const modal = document.getElementById('pixModal');
  if (!modal) return;
  
  const pNameEl = document.getElementById('pixProjName');
  if (pNameEl) pNameEl.textContent = projName ? `Projeto: ${projName}` : 'Pagamento de Projeto';
  
  const valEl = document.getElementById('pixPendingVal');
  if (valEl) {
    valEl.textContent = amount > 0 ? fmt(amount) : (document.getElementById('totalRest')?.textContent || 'R$ 0,00');
  }
  
  const keyEl = document.getElementById('pixKeyDisplay');
  if (keyEl) keyEl.value = pixKey || 'Chave não cadastrada';
  
  const nameEl = document.getElementById('pixNameDisplay');
  if (nameEl) nameEl.textContent = pixName || companyName || 'MAVIC Arquitetura';
  
  const bankEl = document.getElementById('pixBankDisplay');
  if (bankEl) bankEl.textContent = pixBank || 'Principal';
  
  const waBtn = document.getElementById('pixSendWaBtn');
  if (waBtn) {
    const text = encodeURIComponent(`Olá! Segue o comprovante de pagamento do projeto ${projName ? `"${projName}"` : ''} — ${clientName}.`);
    waBtn.href = `https://wa.me/?text=${text}`;
  }
  
  modal.classList.remove('d-none');
}

function closePixModal() {
  document.getElementById('pixModal')?.classList.add('d-none');
}

function copyPixKeyFromModal() {
  if (!pixKey) return showToast('Chave Pix não encontrada', 'warning');
  if (navigator.clipboard && navigator.clipboard.writeText) {
    navigator.clipboard.writeText(pixKey).then(() => {
      showToast('Chave Pix copiada com sucesso!', 'success');
    }).catch(() => {
      legacyCopyPix();
    });
  } else {
    legacyCopyPix();
  }
}

function legacyCopyPix() {
  const inp = document.getElementById('pixKeyDisplay');
  if (inp) {
    inp.select();
    inp.setSelectionRange(0, 99999);
    try {
      document.execCommand('copy');
      showToast('Chave Pix copiada com sucesso!', 'success');
    } catch(e) {
      showToast('Selecione e copie a chave manualmente', 'info');
    }
  }
}

// ══════════════════════════════════════════
//  RECIBO EM PDF (mesmo modelo usado pelo admin)
// ══════════════════════════════════════════
async function downloadClientReceiptPDF(projId, payId) {
  const p = projects.find(x => x.id === projId);
  if (!p) return;
  const pay = (p.payments || []).find(x => x.id === payId);
  if (!pay) return;

  const isMobile = isMobileDevice();
  let previewTab = null;
  if (!isMobile) {
    try {
      previewTab = window.open('', '_blank');
    } catch(e) {}
  }

  const pDate = pay.date ? new Date(pay.date + 'T12:00:00') : new Date();
  const mesesExtenso = ['janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', 'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro'];
  const formattedDate = `${pDate.getDate()} de ${mesesExtenso[pDate.getMonth()]} de ${pDate.getFullYear()}`;

  const wrapper = document.createElement('div');
  wrapper.style.position = 'absolute';
  wrapper.style.left = '-9999px';
  wrapper.style.top = '-9999px';
  wrapper.innerHTML = `
    <div style="width:190mm;box-sizing:border-box;padding:25px;background:#fff;color:#111;font-family:'Inter',sans-serif;border:2px dotted #4b5563;border-radius:8px">
      <div class="receipt-header">
        <div class="receipt-logo-area">
          <img src="LOGO NOVA.png" alt="MAVIC" class="receipt-logo">
          <span class="receipt-brand-text">${companyName}</span>
        </div>
        <div class="receipt-title-box">
          <h2 class="receipt-title">RECIBO</h2>
          <div class="receipt-number">Nº REC-${pay.id}</div>
        </div>
      </div>
      <div class="receipt-value-box">
        <span class="receipt-val-lbl">VALOR:</span>
        <span class="receipt-val-num">${fmt(pay.amount)}</span>
      </div>
      <div class="receipt-body">
        <p style="text-align:justify;line-height:2">
          Recebemos de <strong>${clientName}</strong>,
          inscrito(a) no CPF/CNPJ sob o nº <strong>${clientDoc ? formatDocMask(clientDoc) : 'Não informado'}</strong>,
          residente em <strong>${clientAddress || 'Não informado'}</strong>,
          a importância de <strong>${valorPorExtenso(pay.amount)}</strong>,
          referente aos serviços prestados no projeto <strong>${p.name}</strong>.
        </p>
        <p style="margin-top:35px;text-align:right">${formattedDate}.</p>
      </div>
      <div class="receipt-footer">
        <div class="receipt-signature-line"></div>
        <div class="receipt-emissor-name">${companyName}</div>
        <div class="receipt-emissor-doc">CPF/CNPJ: ${companyDoc ? formatDocMask(companyDoc) : 'Não informado'}</div>
      </div>
    </div>
  `;
  document.body.appendChild(wrapper);

  const cleanClient = clientName.replace(/[^\w\s-]/g, '').trim().replace(/\s+/g, '_');
  const filename = `Recibo_${pay.id}_${cleanClient || 'Cliente'}.pdf`;
  const opt = {
    margin:       [10, 10, 10, 10],
    filename:     filename,
    image:        { type: 'jpeg', quality: 0.98 },
    html2canvas:  pdfCanvasOpts(),
    jsPDF:        { unit: 'mm', format: 'a4', orientation: 'portrait' }
  };

  showToast('Gerando PDF...', 'info');
  try {
    await loadHtml2Pdf();
    const pdfBlob = await html2pdf().from(wrapper.firstElementChild).set(opt).outputPdf('blob');
    await shareOrOpenPdfBlob(pdfBlob, filename, {
      title: `Recibo - ${clientName || 'Cliente'}`,
      text: `Recibo de Pagamento - ${p.name || 'Projeto'}`,
      previewTab
    });
  } catch (err) {
    console.error('Erro ao gerar PDF:', err);
    if (previewTab) previewTab.close();
    showToast('Erro ao gerar PDF', 'error');
  } finally {
    if (wrapper && wrapper.parentNode) {
      document.body.removeChild(wrapper);
    }
  }
}

function valorPorExtenso(v) {
  if (v === 0) return 'zero reais';

  const singulares = ['real', 'centavo'];
  const plurais = ['reais', 'centavos'];

  const unidades = ['', 'um', 'dois', 'três', 'quatro', 'cinco', 'seis', 'sete', 'oito', 'nove'];
  const dezenas = ['', 'dez', 'vinte', 'trinta', 'quarenta', 'cinquenta', 'sessenta', 'setenta', 'oitenta', 'noventa'];
  const dezenas10_19 = ['dez', 'onze', 'doze', 'treze', 'quatorze', 'quinze', 'dezesseis', 'dezessete', 'dezoito', 'dezenove'];
  const centenas = ['', 'cento', 'duzentos', 'trezentos', 'quatrocentos', 'quinhentos', 'seiscentos', 'setecentos', 'oitocentos', 'novecentos'];

  function escreverInteiro(n) {
    if (n === 0) return '';
    if (n === 100) return 'cem';

    let partes = [];
    const c = Math.floor(n / 100);
    const d = Math.floor((n % 100) / 10);
    const u = n % 10;

    if (c > 0) partes.push(centenas[c]);
    if (d === 1) {
      partes.push(dezenas10_19[u]);
    } else {
      if (d > 1) partes.push(dezenas[d]);
      if (u > 0) partes.push(unidades[u]);
    }
    return partes.filter(x => x).join(' e ');
  }

  function escreverGrupo(n, escala) {
    if (n === 0) return '';
    const text = escreverInteiro(n);
    if (escala === 0) return text;
    if (escala === 1) return text === 'um' ? 'mil' : text + ' mil';
    if (escala === 2) return text === 'um' ? 'um milhão' : text + ' milhões';
    return text;
  }

  const total = parseFloat(v).toFixed(2);
  const [reaisStr, centavosStr] = total.split('.');

  let reais = parseInt(reaisStr);
  let centavos = parseInt(centavosStr);

  let partesReais = [];
  let escala = 0;

  while (reais > 0) {
    const grupo = reais % 1000;
    const descGrupo = escreverGrupo(grupo, escala);
    if (descGrupo) partesReais.unshift(descGrupo);
    reais = Math.floor(reais / 1000);
    escala++;
  }

  let textoReais = '';
  if (partesReais.length > 0) {
    const valReais = parseInt(reaisStr);
    const moeda = valReais === 1 ? singulares[0] : plurais[0];
    textoReais = partesReais.join(' e ') + ' ' + moeda;
  }

  let textoCentavos = '';
  if (centavos > 0) {
    const moedaCentavos = centavos === 1 ? singulares[1] : plurais[1];
    textoCentavos = escreverInteiro(centavos) + ' ' + moedaCentavos;
  }

  if (textoReais && textoCentavos) {
    return textoReais + ' e ' + textoCentavos;
  }
  return textoReais || textoCentavos || 'zero reais';
}

// Formata tamanho de arquivo em bytes para texto amigável (ex: 2.4 MB)
function formatFileSize(bytes) {
  if (!bytes || bytes <= 0) return '0 B';
  const k = 1024;
  const sizes = ['B', 'KB', 'MB', 'GB'];
  const i = Math.floor(Math.log(bytes) / Math.log(k));
  return parseFloat((bytes / Math.pow(k, i)).toFixed(1)) + ' ' + sizes[i];
}

// ══════════════════════════════════════════
//  LIGHTBOX IMERSIVO DE RENDERS & ARQUIVOS
// ══════════════════════════════════════════
let currentLightboxProjId = null;
let currentLightboxIndex = 0;
let lightboxZoom = 1;
let lightboxPanX = 0;
let lightboxPanY = 0;
let isLightboxDragging = false;
let lightboxDragStartX = 0;
let lightboxDragStartY = 0;

function openReviewLightbox(projId, fileIndex = 0) {
  const p = projects.find(x => x.id === projId);
  if (!p || !Array.isArray(p.reviewFiles) || !p.reviewFiles.length) return;

  currentLightboxProjId = projId;
  currentLightboxIndex = Math.max(0, Math.min(fileIndex, p.reviewFiles.length - 1));
  lightboxZoom = 1;
  lightboxPanX = 0;
  lightboxPanY = 0;

  renderLightboxCurrentFile();
  document.getElementById('reviewLightboxModal').classList.remove('d-none');
  document.body.style.overflow = 'hidden';
}

function closeReviewLightbox() {
  const modal = document.getElementById('reviewLightboxModal');
  if (modal) modal.classList.add('d-none');
  document.body.style.overflow = '';
  currentLightboxProjId = null;
}

function renderLightboxCurrentFile() {
  const p = projects.find(x => x.id === currentLightboxProjId);
  if (!p || !p.reviewFiles || !p.reviewFiles.length) return;

  const f = p.reviewFiles[currentLightboxIndex];
  if (!f) return;

  const origUrl = f.originalUrl || f.url || '';
  const prevUrl = f.previewUrl || origUrl;

  document.getElementById('lightboxFileName').textContent = f.name;
  document.getElementById('lightboxCounter').textContent = `${currentLightboxIndex + 1} / ${p.reviewFiles.length}`;

  const dlBtn = document.getElementById('lightboxDownloadBtn');
  if (dlBtn) {
    dlBtn.title = `Baixar "${f.name}" em Alta Resolução`;
  }

  const imgEl = document.getElementById('lightboxImg');
  if (imgEl) {
    imgEl.src = prevUrl || origUrl;
    imgEl.alt = f.name;
  }

  lightboxZoomReset();

  // Renderiza miniaturas no rodapé
  const strip = document.getElementById('lightboxThumbStrip');
  if (strip) {
    if (p.reviewFiles.length > 1) {
      strip.style.display = 'flex';
      strip.innerHTML = p.reviewFiles.map((item, idx) => {
        const itemImg = (item.type && item.type.startsWith('image/')) || /\.(png|jpe?g|webp|gif)$/i.test(item.name);
        const itemUrl = item.previewUrl || item.originalUrl || item.url;
        const isActive = idx === currentLightboxIndex;
        if (itemImg) {
          return `<img src="${itemUrl}" class="lightbox-thumb ${isActive ? 'active' : ''}" onclick="switchLightboxIndex(${idx})" alt="${escapeHtml(item.name)}">`;
        }
        return `<div class="lightbox-thumb-icon ${isActive ? 'active' : ''}" onclick="switchLightboxIndex(${idx})"><i class="bi bi-file-earmark"></i></div>`;
      }).join('');
    } else {
      strip.style.display = 'none';
      strip.innerHTML = '';
    }
  }

  // Desabilita/habilita setas
  const prevBtn = document.getElementById('lightboxPrevBtn');
  const nextBtn = document.getElementById('lightboxNextBtn');
  if (prevBtn) prevBtn.style.visibility = p.reviewFiles.length > 1 ? 'visible' : 'hidden';
  if (nextBtn) nextBtn.style.visibility = p.reviewFiles.length > 1 ? 'visible' : 'hidden';
}

function switchLightboxIndex(idx) {
  const p = projects.find(x => x.id === currentLightboxProjId);
  if (!p || !p.reviewFiles) return;
  if (idx < 0) idx = p.reviewFiles.length - 1;
  if (idx >= p.reviewFiles.length) idx = 0;
  currentLightboxIndex = idx;
  renderLightboxCurrentFile();
}

function lightboxNext() {
  switchLightboxIndex(currentLightboxIndex + 1);
}

function lightboxPrev() {
  switchLightboxIndex(currentLightboxIndex - 1);
}

function lightboxZoomIn() {
  lightboxZoom = Math.min(4, lightboxZoom + 0.35);
  lightboxApplyTransform();
}

function lightboxZoomOut() {
  lightboxZoom = Math.max(0.7, lightboxZoom - 0.35);
  if (lightboxZoom <= 1) {
    lightboxPanX = 0;
    lightboxPanY = 0;
  }
  lightboxApplyTransform();
}

function lightboxZoomReset() {
  lightboxZoom = 1;
  lightboxPanX = 0;
  lightboxPanY = 0;
  lightboxApplyTransform();
}

function lightboxApplyTransform() {
  const img = document.getElementById('lightboxImg');
  const levelText = document.getElementById('lightboxZoomLevel');
  if (levelText) levelText.textContent = `${Math.round(lightboxZoom * 100)}%`;
  if (img) {
    img.style.transform = `translate(${lightboxPanX}px, ${lightboxPanY}px) scale(${lightboxZoom})`;
    img.style.cursor = lightboxZoom > 1 ? (isLightboxDragging ? 'grabbing' : 'grab') : 'default';
  }
}

// ══════════════════════════════════════════
//  DOWNLOAD SEGURO DE ARQUIVOS E RENDERS
// ══════════════════════════════════════════
async function downloadFileFromUrl(url, filename = 'arquivo') {
  if (!url) {
    showToast('Link do arquivo indisponível para download', 'warning');
    return false;
  }

  let safeFilename = (filename || 'arquivo').trim().replace(/[/\\?%*:|"<>]/g, '_');
  // Se o nome não contiver extensão, tenta extrair da URL
  if (!/\.[a-zA-Z0-9]{2,5}$/.test(safeFilename)) {
    const cleanUrl = url.split('?')[0].split('#')[0];
    const matchExt = cleanUrl.match(/\.([a-zA-Z0-9]{2,5})$/);
    if (matchExt) safeFilename += '.' + matchExt[1];
  }

  showToast(`Iniciando download de "${safeFilename}"...`, 'info');

  // 1. Tenta download via fetch + Blob (funciona para mesma origem ou Supabase com CORS público)
  try {
    const resp = await fetch(url, { mode: 'cors' });
    if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
    const blob = await resp.blob();

    const blobUrl = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.style.display = 'none';
    a.href = blobUrl;
    a.download = safeFilename;
    document.body.appendChild(a);
    a.click();

    setTimeout(() => {
      document.body.removeChild(a);
      URL.revokeObjectURL(blobUrl);
    }, 25000);

    showToast(`✓ "${safeFilename}" baixado com sucesso!`, 'success');
    return true;
  } catch (err) {
    console.warn('Falha no download via Blob, usando fallback direto do Storage:', err);
  }

  // 2. Fallback: Supabase Storage força Content-Disposition: attachment através do parâmetro ?download=
  try {
    let dlUrl = url;
    if (dlUrl.includes('supabase.co/storage/v1/object/public/') && !dlUrl.includes('download=')) {
      dlUrl += (dlUrl.includes('?') ? '&' : '?') + 'download=' + encodeURIComponent(safeFilename);
    }

    const a = document.createElement('a');
    a.style.display = 'none';
    a.href = dlUrl;
    a.download = safeFilename;
    a.target = '_blank';
    document.body.appendChild(a);
    a.click();

    setTimeout(() => {
      document.body.removeChild(a);
    }, 5000);

    showToast(`Download de "${safeFilename}" iniciado!`, 'success');
    return true;
  } catch (err2) {
    console.error('Falha geral no download:', err2);
    // 3. Último recurso: abre em nova aba
    window.open(url, '_blank');
    showToast('Arquivo aberto no navegador.', 'info');
    return false;
  }
}

async function downloadReviewFile(projId, fileIndex, btnEl = null) {
  const p = projects.find(x => x.id === projId);
  if (!p || !Array.isArray(p.reviewFiles)) return;
  const f = p.reviewFiles[fileIndex];
  if (!f) return;
  const url = f.originalUrl || f.url || f.previewUrl;
  if (!url) {
    showToast('Arquivo indisponível para download', 'warning');
    return;
  }

  let originalHtml = '';
  if (btnEl) {
    originalHtml = btnEl.innerHTML;
    btnEl.innerHTML = `<i class="bi bi-arrow-repeat spinning"></i>`;
    btnEl.disabled = true;
  }

  try {
    await downloadFileFromUrl(url, f.name || `arquivo_${fileIndex + 1}`);
  } finally {
    if (btnEl) {
      btnEl.innerHTML = originalHtml;
      btnEl.disabled = false;
    }
  }
}

async function downloadLightboxCurrentFile() {
  const p = projects.find(x => x.id === currentLightboxProjId);
  if (!p || !Array.isArray(p.reviewFiles)) return;
  const f = p.reviewFiles[currentLightboxIndex];
  if (!f) return;
  const url = f.originalUrl || f.url || f.previewUrl;
  if (!url) {
    showToast('Arquivo indisponível para download', 'warning');
    return;
  }

  const btn = document.getElementById('lightboxDownloadBtn');
  let originalHtml = '';
  if (btn) {
    originalHtml = btn.innerHTML;
    btn.disabled = true;
    btn.innerHTML = `<i class="bi bi-arrow-repeat spinning"></i> <span>Baixando...</span>`;
  }

  try {
    await downloadFileFromUrl(url, f.name || `render_${currentLightboxIndex + 1}.jpg`);
  } finally {
    if (btn) {
      btn.disabled = false;
      btn.innerHTML = originalHtml;
    }
  }
}

async function downloadAllProjectFiles(projId) {
  const p = projects.find(x => x.id === projId);
  if (!p || !Array.isArray(p.reviewFiles) || !p.reviewFiles.length) return;
  
  const total = p.reviewFiles.length;
  showToast(`Preparando ${total} arquivo(s) para download...`, 'info');

  if (window.JSZip) {
    try {
      const zip = new window.JSZip();
      let loaded = 0;

      for (let i = 0; i < total; i++) {
        const f = p.reviewFiles[i];
        const url = f.originalUrl || f.url || f.previewUrl;
        if (!url) continue;

        try {
          const resp = await fetch(url, { mode: 'cors' });
          if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
          const blob = await resp.blob();
          const cleanName = (f.name || `arquivo_${i + 1}`).replace(/[/\\?%*:|"<>]/g, '_');
          zip.file(cleanName, blob);
          loaded++;
        } catch (e) {
          console.warn(`Erro ao baixar "${f.name}" para o ZIP:`, e);
        }
      }

      if (Object.keys(zip.files).length === 0) {
        throw new Error('Nenhum arquivo pôde ser adicionado ao ZIP');
      }

      showToast('Compactando arquivos em formato ZIP...', 'info');
      const zipBlob = await zip.generateAsync({ type: 'blob' });
      const cleanProjName = (p.name || 'Projeto').replace(/[/\\?%*:|"<>]/g, '_');
      const filename = `${cleanProjName} - Renders e Arquivos.zip`;

      const blobUrl = URL.createObjectURL(zipBlob);
      const a = document.createElement('a');
      a.href = blobUrl;
      a.download = filename;
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      setTimeout(() => URL.revokeObjectURL(blobUrl), 10000);

      showToast('🎉 Arquivo ZIP baixado com sucesso!', 'success');
      return;
    } catch (err) {
      console.error('Falha ao gerar ZIP, aplicando fallback sequencial:', err);
      showToast('Compactador indisponível, baixando arquivos individualmente...', 'info');
    }
  }

  // Fallback se JSZip não estiver disponível ou falhar
  for (let i = 0; i < total; i++) {
    const f = p.reviewFiles[i];
    const url = f.originalUrl || f.url || f.previewUrl;
    if (url) {
      await downloadFileFromUrl(url, f.name || `arquivo_${i + 1}`);
      await new Promise(r => setTimeout(r, 600));
    }
  }
  showToast('Download concluído!', 'success');
}

// Eventos de teclado do Lightbox
document.addEventListener('keydown', (e) => {
  const modal = document.getElementById('reviewLightboxModal');
  if (!modal || modal.classList.contains('d-none')) return;

  if (e.key === 'Escape') closeReviewLightbox();
  else if (e.key === 'ArrowRight') lightboxNext();
  else if (e.key === 'ArrowLeft') lightboxPrev();
  else if (e.key === '+' || e.key === '=') lightboxZoomIn();
  else if (e.key === '-' || e.key === '_') lightboxZoomOut();
  else if (e.key === '0') lightboxZoomReset();
});

// Eventos de arrastar e scroll de zoom
document.addEventListener('DOMContentLoaded', () => {
  const viewport = document.getElementById('lightboxViewport');
  const img = document.getElementById('lightboxImg');
  if (viewport && img) {
    viewport.addEventListener('wheel', (e) => {
      e.preventDefault();
      if (e.deltaY < 0) lightboxZoomIn();
      else lightboxZoomOut();
    }, { passive: false });

    img.addEventListener('mousedown', (e) => {
      if (lightboxZoom <= 1) return;
      isLightboxDragging = true;
      lightboxDragStartX = e.clientX - lightboxPanX;
      lightboxDragStartY = e.clientY - lightboxPanY;
      lightboxApplyTransform();
      e.preventDefault();
    });

    window.addEventListener('mousemove', (e) => {
      if (!isLightboxDragging) return;
      lightboxPanX = e.clientX - lightboxDragStartX;
      lightboxPanY = e.clientY - lightboxDragStartY;
      lightboxApplyTransform();
    });

    window.addEventListener('mouseup', () => {
      if (isLightboxDragging) {
        isLightboxDragging = false;
        lightboxApplyTransform();
      }
    });

    // Duplo clique para alternar zoom 100% / 200%
    img.addEventListener('dblclick', () => {
      if (lightboxZoom === 1) {
        lightboxZoom = 2;
      } else {
        lightboxZoomReset();
      }
      lightboxApplyTransform();
    });
  }
});

function lightboxPointAdjustment() {
  const projId = currentLightboxProjId;
  const currentIdx = currentLightboxIndex;
  const p = projects.find(x => x.id === projId);
  if (!p) return;

  const activeFile = (p.reviewFiles || [])[currentIdx];
  closeReviewLightbox();
  clientRequestRevision(projId);

  if (activeFile && currentRevRenderFiles.length > 0) {
    const renderIdx = currentRevRenderFiles.findIndex(f => f.id === activeFile.id || f.name === activeFile.name);
    if (renderIdx > -1) {
      selectRevReqRender(renderIdx);
    }
  }
}

let currentPdfPreviewUrl = '';
let currentPdfPreviewName = '';
let clientPdfDoc = null;
let baseFitScale = 1.0;
let zoomMultiplier = 1.0;
let clientPdfScale = 1.0;
let clientPdfObserver = null;
let activePdfRenderTasks = {};

function loadPdfJs() {
  if (window.pdfjsLib) return Promise.resolve(window.pdfjsLib);
  return new Promise((resolve, reject) => {
    const existing = document.querySelector('script[src*="pdf.min.js"]');
    if (existing) {
      existing.addEventListener('load', () => resolve(window.pdfjsLib));
      existing.addEventListener('error', () => reject(new Error('Erro ao carregar PDF.js')));
      return;
    }
    const script = document.createElement('script');
    script.src = 'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.min.js';
    script.async = true;
    script.onload = () => {
      if (window.pdfjsLib) {
        window.pdfjsLib.GlobalWorkerOptions.workerSrc = 'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.worker.min.js';
        resolve(window.pdfjsLib);
      } else {
        reject(new Error('PDF.js não disponível'));
      }
    };
    script.onerror = () => reject(new Error('Falha ao carregar motor de visualização de PDF'));
    document.head.appendChild(script);
  });
}

function openPdfPreview(url, fileName) {
  const modal = document.getElementById('pdfPreviewModal');
  const title = document.getElementById('pdfPreviewTitle');
  const extBtn = document.getElementById('pdfPreviewExternalBtn');

  currentPdfPreviewUrl = url;
  currentPdfPreviewName = fileName || 'prancha.pdf';

  if (title) title.textContent = currentPdfPreviewName;
  if (extBtn) extBtn.href = url;
  if (modal) modal.classList.remove('d-none');

  renderClientPdfViewer(url);
}

function showPdfFallback(url) {
  const spinner = document.getElementById('pdfViewerLoading');
  const fallback = document.getElementById('pdfViewerFallback');
  const googleBtn = document.getElementById('pdfFallbackGoogleBtn');
  if (spinner) spinner.style.display = 'none';
  if (fallback) {
    fallback.style.display = 'flex';
    if (googleBtn) {
      googleBtn.href = `https://docs.google.com/viewer?url=${encodeURIComponent(url)}&embedded=true`;
    }
  }
}

async function renderClientPdfViewer(url) {
  const container = document.getElementById('pdfPagesScrollContainer');
  const spinner = document.getElementById('pdfViewerLoading');
  const spinnerText = document.getElementById('pdfViewerLoadingText');
  const spinnerSubtext = document.getElementById('pdfViewerLoadingSubtext');
  const fallback = document.getElementById('pdfViewerFallback');
  const pageCountEl = document.getElementById('pdfViewerPageCount');
  const iframe = document.getElementById('pdfPreviewIframe');

  // Cancela tarefas ativas anteriores
  Object.values(activePdfRenderTasks).forEach(t => {
    try { t.cancel(); } catch(e) {}
  });
  activePdfRenderTasks = {};

  if (clientPdfObserver) {
    try { clientPdfObserver.disconnect(); } catch(e) {}
    clientPdfObserver = null;
  }

  if (container) container.innerHTML = '';
  if (fallback) fallback.style.display = 'none';
  if (iframe) iframe.style.display = 'none';
  if (spinner) {
    spinner.style.opacity = '1';
    spinner.style.display = 'flex';
  }
  if (spinnerText) spinnerText.textContent = 'Carregando prancha PDF...';
  if (spinnerSubtext) spinnerSubtext.textContent = 'Aguarde alguns instantes';

  let loadedFirstPage = false;
  const timeoutId = setTimeout(() => {
    if (!loadedFirstPage) {
      console.warn('PDF muito pesado para renderizar na memória do celular, aplicando fallback.');
      showPdfFallback(url);
    }
  }, 14000);

  try {
    const pdfjs = await loadPdfJs();
    const loadingTask = pdfjs.getDocument({
      url: url,
      cMapUrl: 'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/cmaps/',
      cMapPacked: true
    });

    loadingTask.onProgress = (progress) => {
      if (progress.total > 0 && spinnerSubtext) {
        const pct = Math.round((progress.loaded / progress.total) * 100);
        spinnerSubtext.textContent = `Baixando prancha... ${pct}%`;
      }
    };

    clientPdfDoc = await loadingTask.promise;
    const numPages = clientPdfDoc.numPages;
    if (pageCountEl) pageCountEl.textContent = `${numPages} página${numPages > 1 ? 's' : ''}`;
    if (spinnerText) spinnerText.textContent = 'Renderizando prancha...';
    if (spinnerSubtext) spinnerSubtext.textContent = 'Preparando página 1 em alta definição';

    // Determina a largura disponível para ajustar à tela do celular ou desktop
    const containerWidth = Math.min(window.innerWidth - 24, (container?.clientWidth || 700) - 20);
    const firstPage = await clientPdfDoc.getPage(1);
    const unscaledViewport = firstPage.getViewport({ scale: 1.0 });
    baseFitScale = Math.min(2.5, Math.max(0.04, (containerWidth / unscaledViewport.width)));
    zoomMultiplier = 1.0;
    clientPdfScale = baseFitScale * zoomMultiplier;
    updateClientPdfZoomText();

    // Cria placeholders leves e limpos para todas as páginas (sem fundo branco artificial)
    for (let p = 1; p <= numPages; p++) {
      const pageWrap = document.createElement('div');
      pageWrap.className = 'pdf-page-wrapper';
      pageWrap.id = `client-page-wrap-${p}`;
      pageWrap.dataset.pageNumber = p;
      pageWrap.style.cssText = 'position:relative;display:flex;flex-direction:column;align-items:center;margin-bottom:24px;width:100%;max-width:100%;background:transparent;flex-shrink:0;flex-grow:0';

      const skeleton = document.createElement('div');
      skeleton.className = 'pdf-page-skeleton';
      const ar = (unscaledViewport.width / unscaledViewport.height) || 1.41;
      const estH = Math.round(containerWidth / ar);
      skeleton.style.cssText = `width:100%;max-width:${containerWidth}px;aspect-ratio:${ar};min-height:${estH}px;display:flex;flex-direction:column;align-items:center;justify-content:center;color:var(--text3);font-size:12px;background:rgba(255,255,255,0.03);border-radius:6px;border:1px dashed rgba(255,255,255,0.1);gap:6px;flex-shrink:0`;
      skeleton.innerHTML = `<span class="spin" style="width:20px;height:20px;border-width:2px;display:inline-block"></span><span style="font-size:11px;color:#aaa">Página ${p} de ${numPages}</span>`;
      pageWrap.appendChild(skeleton);

      const numTag = document.createElement('div');
      numTag.className = 'pdf-page-num-tag';
      numTag.style.cssText = 'font-size:11px;font-weight:600;color:rgba(255,255,255,0.7);padding:3px 12px;border-radius:20px;background:rgba(255,255,255,0.08);margin-top:8px;display:inline-block;letter-spacing:0.3px;flex-shrink:0';
      numTag.textContent = `Página ${p} de ${numPages}`;
      pageWrap.appendChild(numTag);

      container.appendChild(pageWrap);
    }

    // Configura IntersectionObserver para renderizar páginas conforme o usuário rola
    if ('IntersectionObserver' in window) {
      clientPdfObserver = new IntersectionObserver((entries) => {
        entries.forEach(entry => {
          if (entry.isIntersecting) {
            const pNum = parseInt(entry.target.dataset.pageNumber, 10);
            if (pNum && !entry.target.dataset.rendered) {
              entry.target.dataset.rendered = 'rendering';
              renderClientSinglePage(pNum, entry.target);
            }
          }
        });
      }, {
        root: container,
        rootMargin: '350px 0px',
        threshold: 0.01
      });

      container.querySelectorAll('.pdf-page-wrapper').forEach(el => clientPdfObserver.observe(el));
    }

    // Renderiza a Página 1 IMEDIATAMENTE
    const page1Wrap = document.getElementById('client-page-wrap-1');
    if (page1Wrap) {
      page1Wrap.dataset.rendered = 'rendering';
      await renderClientSinglePage(1, page1Wrap);
    }

    // Marca sucesso e ESCONDE O SPINNER IMEDIATAMENTE
    loadedFirstPage = true;
    clearTimeout(timeoutId);
    if (spinner) {
      spinner.style.opacity = '0';
      setTimeout(() => { if (spinner) spinner.style.display = 'none'; }, 200);
    }

    // Se não suportar IntersectionObserver, renderiza em background sem travar
    if (!('IntersectionObserver' in window)) {
      for (let p = 2; p <= numPages; p++) {
        const wrap = document.getElementById(`client-page-wrap-${p}`);
        if (wrap && !wrap.dataset.rendered) {
          wrap.dataset.rendered = 'rendering';
          await renderClientSinglePage(p, wrap);
        }
      }
    }
  } catch (err) {
    clearTimeout(timeoutId);
    console.warn('Falha no renderizador PDF.js, aplicando fallback:', err);
    showPdfFallback(url);
  }
}

async function renderClientSinglePage(pageNum, pageWrap) {
  if (!clientPdfDoc || !pageWrap) return;

  if (activePdfRenderTasks[pageNum]) {
    try { activePdfRenderTasks[pageNum].cancel(); } catch(e) {}
    delete activePdfRenderTasks[pageNum];
  }

  try {
    const page = await clientPdfDoc.getPage(pageNum);
    const dpr = Math.min(window.devicePixelRatio || 1, 1.75);
    const viewport = page.getViewport({ scale: clientPdfScale * dpr });

    let canvas = pageWrap.querySelector('canvas');
    if (!canvas) {
      canvas = document.createElement('canvas');
      const numTag = pageWrap.querySelector('.pdf-page-num-tag');
      if (numTag) {
        pageWrap.insertBefore(canvas, numTag);
      } else {
        pageWrap.appendChild(canvas);
      }
    }

    const ctx = canvas.getContext('2d');
    canvas.height = Math.floor(viewport.height);
    canvas.width = Math.floor(viewport.width);
    
    const displayWidth = Math.round(viewport.width / dpr);
    const displayHeight = Math.round(viewport.height / dpr);
    const ar = (viewport.width / viewport.height) || 1.41;

    canvas.style.display = 'block';
    canvas.style.flexShrink = '0';
    canvas.style.borderRadius = '6px';
    canvas.style.boxShadow = '0 6px 24px rgba(0,0,0,0.55)';
    canvas.style.background = '#ffffff';

    if (zoomMultiplier <= 1.05) {
      canvas.style.width = '100%';
      canvas.style.maxWidth = displayWidth + 'px';
      canvas.style.height = 'auto';
      canvas.style.aspectRatio = `${ar}`;
    } else {
      canvas.style.width = displayWidth + 'px';
      canvas.style.maxWidth = 'none';
      canvas.style.height = displayHeight + 'px';
    }

    const skeleton = pageWrap.querySelector('.pdf-page-skeleton');
    if (skeleton) skeleton.remove();

    // Elimina qualquer espaço ou fundo artificial do invólucro
    pageWrap.style.flexShrink = '0';
    pageWrap.style.minHeight = 'auto';
    pageWrap.style.background = 'transparent';
    pageWrap.style.boxShadow = 'none';

    const renderTask = page.render({
      canvasContext: ctx,
      viewport: viewport
    });
    activePdfRenderTasks[pageNum] = renderTask;

    await renderTask.promise;
    pageWrap.dataset.rendered = 'true';
  } catch (err) {
    if (err && (err.name === 'RenderingCancelledException' || err.message?.includes('cancelled'))) {
      return;
    }
    console.warn(`Erro ao renderizar prancha página ${pageNum}:`, err);
    pageWrap.dataset.rendered = 'error';
    const skeleton = pageWrap.querySelector('.pdf-page-skeleton');
    if (skeleton) {
      skeleton.innerHTML = `<span style="color:#ef4444;font-size:11px"><i class="bi bi-exclamation-triangle"></i> Falha ao desenhar página ${pageNum}</span>`;
    }
  } finally {
    delete activePdfRenderTasks[pageNum];
  }
}

function changePdfZoom(delta) {
  if (!clientPdfDoc) return;
  zoomMultiplier = Math.min(3.5, Math.max(0.5, zoomMultiplier + delta));
  clientPdfScale = baseFitScale * zoomMultiplier;
  updateClientPdfZoomText();
  applyZoomToAllPages();
}

function resetPdfZoom() {
  if (!clientPdfDoc) return;
  const container = document.getElementById('pdfPagesScrollContainer');
  const containerWidth = Math.min(window.innerWidth - 24, (container?.clientWidth || 700) - 20);
  clientPdfDoc.getPage(1).then(p => {
    const unscaled = p.getViewport({ scale: 1.0 });
    baseFitScale = Math.min(2.5, Math.max(0.04, (containerWidth / unscaled.width)));
    zoomMultiplier = 1.0;
    clientPdfScale = baseFitScale * zoomMultiplier;
    updateClientPdfZoomText();
    applyZoomToAllPages();
  });
}

function applyZoomToAllPages() {
  if (!clientPdfDoc) return;
  const container = document.getElementById('pdfPagesScrollContainer');
  if (!container) return;

  Object.values(activePdfRenderTasks).forEach(t => {
    try { t.cancel(); } catch(e) {}
  });
  activePdfRenderTasks = {};

  const wrappers = container.querySelectorAll('.pdf-page-wrapper');
  wrappers.forEach(wrap => {
    wrap.dataset.rendered = '';
    const canvas = wrap.querySelector('canvas');
    if (canvas) {
      if (zoomMultiplier <= 1.05) {
        canvas.style.maxWidth = '100%';
      } else {
        canvas.style.maxWidth = 'none';
      }
    }
    const rect = wrap.getBoundingClientRect();
    const isVisible = (rect.top < window.innerHeight + 250 && rect.bottom > -250);
    if (isVisible) {
      wrap.dataset.rendered = 'rendering';
      const pNum = parseInt(wrap.dataset.pageNumber, 10);
      renderClientSinglePage(pNum, wrap);
    }
  });
}

function updateClientPdfZoomText() {
  const el = document.getElementById('pdfZoomLevelText');
  if (el) el.textContent = `${Math.round(zoomMultiplier * 100)}%`;
}

async function downloadCurrentPdfPreview() {
  if (!currentPdfPreviewUrl) return;
  const btn = document.getElementById('pdfPreviewDownloadBtn');
  let origHtml = '';
  if (btn) {
    origHtml = btn.innerHTML;
    btn.disabled = true;
    btn.innerHTML = `<span class="spin" style="width:14px;height:14px;border-width:2px;display:inline-block"></span>`;
  }
  try {
    await downloadFileFromUrl(currentPdfPreviewUrl, currentPdfPreviewName || 'prancha.pdf');
  } finally {
    if (btn) {
      btn.disabled = false;
      btn.innerHTML = origHtml;
    }
  }
}

function closePdfPreview() {
  const modal = document.getElementById('pdfPreviewModal');
  const iframe = document.getElementById('pdfPreviewIframe');
  const container = document.getElementById('pdfPagesScrollContainer');
  const fallback = document.getElementById('pdfViewerFallback');

  Object.values(activePdfRenderTasks).forEach(t => {
    try { t.cancel(); } catch(e) {}
  });
  activePdfRenderTasks = {};

  if (clientPdfObserver) {
    try { clientPdfObserver.disconnect(); } catch(e) {}
    clientPdfObserver = null;
  }

  if (container) container.innerHTML = '';
  if (fallback) fallback.style.display = 'none';
  if (iframe) iframe.src = 'about:blank';
  if (modal) modal.classList.add('d-none');
  clientPdfDoc = null;
  currentPdfPreviewUrl = '';
  currentPdfPreviewName = '';
  zoomMultiplier = 1.0;
}

document.addEventListener('DOMContentLoaded',loadData);

// ══════════════════════════════════════════
//  ORÇAMENTOS PARA APROVAR (aceite online)
//  O estúdio libera o orçamento no portal; o cliente aceita digitando
//  o nome e marcando "Li e concordo", ou pede alteração.
// ══════════════════════════════════════════
let pbCurrentId = null;

async function postEdgeFnJson(body) {
  try {
    const res = await fetch(EDGE_FN, {
      method: 'POST',
      headers: edgeHeaders({ 'Content-Type': 'application/json' }),
      body: JSON.stringify({ ...body, nome: clientName, token: clientToken })
    });
    const data = await res.json().catch(() => ({}));
    return { ok: res.ok, status: res.status, data };
  } catch (e) {
    return { ok: false, status: 0, data: {} };
  }
}

function pbDate(iso) {
  return iso ? new Date(iso + (iso.length === 10 ? 'T12:00:00' : '')).toLocaleDateString('pt-BR') : '';
}
function pbDateTime(iso) {
  if (!iso) return '';
  const d = new Date(iso);
  return `${d.toLocaleDateString('pt-BR')} às ${d.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' })}`;
}
function pbLines(text) {
  return String(text || '').split(/\r?\n/).map(l => l.replace(/^[\s•\-–*]+/, '').trim()).filter(Boolean);
}

function renderPortalBudgets() {
  const box = document.getElementById('portalBudgets');
  if (!box) return;
  // Primeiro os que esperam aceite, depois os aceitos e por último os vencidos
  const rank = (x) => (x.acceptance ? 1 : x.expired ? 2 : 0);
  const list = (portalBudgets || []).filter(x => x.acceptance || !x.expired).slice().sort((a, b) => (rank(a) - rank(b)) || ((b.id || 0) - (a.id || 0)));
  if (!list.length) { box.classList.add('d-none'); box.innerHTML = ''; return; }
  box.classList.remove('d-none');
  const pending = list.filter(b => !b.acceptance && !b.expired).length;
  const esc = escapeHtml;

  box.innerHTML = `
    <div class="pb-head">
      <div>
        <div class="pb-eyebrow">Orçamentos</div>
        <h2 class="pb-title">${pending ? (pending === 1 ? 'Você tem 1 orçamento para aprovar' : `Você tem ${pending} orçamentos para aprovar`) : 'Seus orçamentos'}</h2>
      </div>
    </div>
    <div class="pb-list">
      ${list.map((b, i) => {
        const items = Array.isArray(b.items) ? b.items : [];
        const sub = items.reduce((s, x) => s + (parseFloat(x.price || 0) * (parseInt(x.qty || 1) || 1)), 0);
        const disc = parseFloat(b.discount || 0) || 0;
        const total = b.total != null ? b.total : Math.max(0, sub - disc);
        const inc = pbLines(b.scopeIn), exc = pbLines(b.scopeOut), notes = pbLines(b.notes);
        const cond = [];
        if (b.deadline) cond.push(['Prazo', esc(b.deadline)]);
        if (b.paymentTerms) cond.push(['Pagamento', esc(b.paymentTerms)]);
        if (b.showPix && pixKey) cond.push(['Chave Pix', `${esc(pixKey)}${pixName ? `<small>${esc(pixName)}${pixBank ? ' · ' + esc(pixBank) : ''}</small>` : ''}`]);

        let foot;
        if (b.acceptance) {
          foot = `<div class="pb-state is-ok"><i class="bi bi-patch-check-fill"></i><div><strong>Orçamento aceito</strong><span>Assinado como ${esc(b.acceptance.name)} em ${pbDateTime(b.acceptance.at)}. O estúdio já foi avisado.</span></div></div>`;
        } else if (b.expired) {
          foot = `<div class="pb-state is-warn"><i class="bi bi-hourglass-bottom"></i><div><strong>Este orçamento venceu em ${pbDate(b.validUntil)}</strong><span>Fale com o estúdio para receber uma versão atualizada.</span></div></div>`;
        } else {
          foot = `${b.changeRequest ? `<div class="pb-state is-info"><i class="bi bi-chat-left-text"></i><div><strong>Você pediu alteração em ${pbDateTime(b.changeRequest.at)}</strong><span>"${esc(b.changeRequest.message)}". Se o estúdio enviar uma nova versão, ela aparece aqui.</span></div></div>` : ''}
            <div class="pb-actions">
              <button class="pb-btn pb-btn-ghost" onclick="openBudgetChangeModal(${b.id})"><i class="bi bi-chat-left-text"></i> Pedir alteração</button>
              <button class="pb-btn pb-btn-primary" onclick="openBudgetAcceptModal(${b.id})"><i class="bi bi-check2-circle"></i> Aceitar orçamento</button>
            </div>`;
        }

        return `
        <article class="pcard pb-card${b.acceptance ? ' is-accepted' : ''}" style="--i:${i}">
          <div class="pb-card-top">
            <div class="pb-num">Orçamento Nº ${esc(String(b.number || b.id))}${b.projectType ? ` · ${esc(b.projectType)}` : ''}</div>
            ${b.validUntil && !b.acceptance ? `<span class="pb-valid${b.expired ? ' is-late' : ''}"><i class="bi bi-calendar3"></i> ${b.expired ? 'Venceu' : 'Válido até'} ${pbDate(b.validUntil)}</span>` : ''}
          </div>
          <h3 class="pb-name">${esc(b.title || 'Projeto')}</h3>

          <div class="pb-items">
            ${items.map(x => {
              const q = parseInt(x.qty || 1) || 1;
              return `<div class="pb-item">
                <div class="pb-item-main"><strong>${esc(x.desc || '')}</strong>${x.note ? `<span>${esc(x.note)}</span>` : ''}</div>
                <div class="pb-item-val">${q > 1 ? `<span>${q} × ${fmt(x.price)}</span>` : ''}<strong>${fmt((parseFloat(x.price || 0)) * q)}</strong></div>
              </div>`;
            }).join('')}
          </div>

          <div class="pb-total">
            ${disc > 0 ? `<div class="pb-total-row"><span>Subtotal</span><span>${fmt(sub)}</span></div><div class="pb-total-row"><span>Desconto</span><span>− ${fmt(disc)}</span></div>` : ''}
            <div class="pb-total-row is-main"><span>Total</span><strong>${fmt(total)}</strong></div>
          </div>

          ${cond.length ? `<div class="pb-cond">${cond.map(c => `<div><span>${c[0]}</span><strong>${c[1]}</strong></div>`).join('')}</div>` : ''}

          ${(inc.length || exc.length || notes.length) ? `<div class="pb-scope">
            ${inc.length ? `<div><div class="pb-lbl">Incluso</div><ul class="is-in">${inc.map(t => `<li>${esc(t)}</li>`).join('')}</ul></div>` : ''}
            ${exc.length ? `<div><div class="pb-lbl">Não incluso</div><ul>${exc.map(t => `<li>${esc(t)}</li>`).join('')}</ul></div>` : ''}
            ${notes.length ? `<div><div class="pb-lbl">Observações</div><ul>${notes.map(t => `<li>${esc(t)}</li>`).join('')}</ul></div>` : ''}
          </div>` : ''}

          <div class="pb-foot">${foot}</div>
        </article>`;
      }).join('')}
    </div>`;
}

function openBudgetAcceptModal(id) {
  const b = portalBudgets.find(x => x.id === id);
  if (!b) return;
  pbCurrentId = id;
  document.getElementById('pbAcceptSummary').innerHTML = `
    <span>Orçamento Nº ${escapeHtml(String(b.number || b.id))}</span>
    <strong>${escapeHtml(b.title || '')}</strong>
    <em>${fmt(b.total)}</em>`;
  const nameInp = document.getElementById('pbAcceptName');
  nameInp.value = '';
  document.getElementById('pbAcceptAgree').checked = false;
  updateBudgetAcceptButton();
  document.getElementById('budgetAcceptModal').classList.remove('d-none');
  setTimeout(() => nameInp.focus(), 60);
}

function closeBudgetAcceptModal() {
  document.getElementById('budgetAcceptModal').classList.add('d-none');
}

function updateBudgetAcceptButton() {
  const name = document.getElementById('pbAcceptName').value.trim();
  const agreed = document.getElementById('pbAcceptAgree').checked;
  document.getElementById('pbAcceptBtn').disabled = !(name.length >= 3 && agreed);
}

async function confirmBudgetAccept() {
  const btn = document.getElementById('pbAcceptBtn');
  const name = document.getElementById('pbAcceptName').value.trim();
  const agreed = document.getElementById('pbAcceptAgree').checked;
  if (!pbCurrentId || name.length < 3 || !agreed) return;
  btn.disabled = true;
  const old = btn.innerHTML;
  btn.innerHTML = '<i class="bi bi-arrow-repeat spinning"></i> Enviando…';
  const r = await postEdgeFnJson({ action: 'accept_budget', budgetId: pbCurrentId, signerName: name, agreed: true });
  btn.innerHTML = old;
  if (r.ok) {
    const b = portalBudgets.find(x => x.id === pbCurrentId);
    if (b) { b.acceptance = r.data.acceptance || { name, at: new Date().toISOString() }; b.changeRequest = null; }
    closeBudgetAcceptModal();
    renderPortalBudgets();
    showToast('Orçamento aceito! O estúdio já foi avisado.', 'success');
  } else {
    btn.disabled = false;
    const err = r.data && r.data.error;
    const msg = err === 'budget_expired' ? 'Este orçamento venceu. Fale com o estúdio para receber uma versão atualizada.'
      : err === 'budget_not_found' ? 'Este orçamento não está mais disponível. Atualize a página.'
      : 'Não foi possível registrar o aceite. Verifique sua conexão e tente de novo.';
    showToast(msg, 'error');
  }
}

function openBudgetChangeModal(id) {
  pbCurrentId = id;
  const t = document.getElementById('pbChangeMsg');
  t.value = '';
  document.getElementById('pbChangeBtn').disabled = true;
  document.getElementById('budgetChangeModal').classList.remove('d-none');
  setTimeout(() => t.focus(), 60);
}

function closeBudgetChangeModal() {
  document.getElementById('budgetChangeModal').classList.add('d-none');
}

async function confirmBudgetChange() {
  const btn = document.getElementById('pbChangeBtn');
  const message = document.getElementById('pbChangeMsg').value.trim();
  if (!pbCurrentId || !message) return;
  btn.disabled = true;
  const r = await postEdgeFnJson({ action: 'request_budget_change', budgetId: pbCurrentId, message });
  if (r.ok) {
    const b = portalBudgets.find(x => x.id === pbCurrentId);
    if (b) b.changeRequest = { message, at: new Date().toISOString() };
    closeBudgetChangeModal();
    renderPortalBudgets();
    showToast('Pedido enviado! O estúdio vai te responder.', 'success');
  } else {
    btn.disabled = false;
    showToast('Não foi possível enviar. Verifique sua conexão e tente de novo.', 'error');
  }
}

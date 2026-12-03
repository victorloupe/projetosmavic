/* ══════════════════════════════════════════
   MAVIC — PDF do orçamento com texto real (pdfmake)
   Texto selecionável, fontes da marca embutidas, quebra de página
   sem cortar itens e rodapé com número de página.
   ══════════════════════════════════════════ */

const ORC_PDF_COLORS = {
  ink: '#1C1B19',
  mute: '#6F675F',
  faint: '#A1978C',
  line: '#E6DFD5',
  soft: '#F7F3EE',
  accent: '#92623A'
};

let _pdfMakePromise = null;
function loadPdfMake() {
  if (window.pdfMake && window.pdfMake.createPdf) return Promise.resolve(window.pdfMake);
  if (_pdfMakePromise) return _pdfMakePromise;
  _pdfMakePromise = new Promise((resolve, reject) => {
    const s = document.createElement('script');
    s.src = 'https://cdnjs.cloudflare.com/ajax/libs/pdfmake/0.2.10/pdfmake.min.js';
    s.onload = () => resolve(window.pdfMake);
    s.onerror = () => { _pdfMakePromise = null; reject(new Error('Erro ao carregar o motor de PDF')); };
    document.head.appendChild(s);
  });
  return _pdfMakePromise;
}

function orcPdfFonts() {
  const u = (f) => new URL('fonts/pdf/' + f, location.href).href;
  const J4 = u('PlusJakartaSans_400Regular.ttf');
  const J6 = u('PlusJakartaSans_600SemiBold.ttf');
  const J7 = u('PlusJakartaSans_700Bold.ttf');
  const O5 = u('Outfit_500Medium.ttf');
  const O6 = u('Outfit_600SemiBold.ttf');
  return {
    Jakarta: { normal: J4, bold: J7, italics: J4, bolditalics: J7 },
    JakartaSemi: { normal: J6, bold: J7, italics: J6, bolditalics: J7 },
    Outfit: { normal: O5, bold: O6, italics: O5, bolditalics: O6 }
  };
}

// Converte qualquer imagem (URL, data: ou webp) em JPEG/PNG dataURL, reduzindo o tamanho
function orcPdfImage(src, maxSide = 1400, keepPng = false) {
  return new Promise((resolve) => {
    if (!src) return resolve(null);
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.onload = () => {
      try {
        const k = Math.min(1, maxSide / Math.max(img.naturalWidth, img.naturalHeight));
        const c = document.createElement('canvas');
        c.width = Math.max(1, Math.round(img.naturalWidth * k));
        c.height = Math.max(1, Math.round(img.naturalHeight * k));
        const ctx = c.getContext('2d');
        if (!keepPng) { ctx.fillStyle = '#fff'; ctx.fillRect(0, 0, c.width, c.height); }
        ctx.drawImage(img, 0, 0, c.width, c.height);
        resolve(keepPng ? c.toDataURL('image/png') : c.toDataURL('image/jpeg', 0.86));
      } catch (e) { resolve(null); }
    };
    img.onerror = () => resolve(null);
    img.src = src;
  });
}

function orcPdfDate(iso) {
  return iso ? new Date(iso + 'T12:00:00').toLocaleDateString('pt-BR') : '';
}

function orcPdfDaysBetween(a, b) {
  if (!a || !b) return null;
  const d = Math.round((new Date(b + 'T12:00:00') - new Date(a + 'T12:00:00')) / 864e5);
  return d > 0 ? d : null;
}

function orcPdfLines(text) {
  return String(text || '').split(/\r?\n/).map(l => l.replace(/^[\s•\-–*]+/, '').trim()).filter(Boolean);
}

function orcPdfLabel(text, extra) {
  return Object.assign({ text: text.toUpperCase(), style: 'lbl' }, extra || {});
}

async function buildOrcamentoPdfBlob(b) {
  const C = ORC_PDF_COLORS;
  const pdfMake = await loadPdfMake();

  const isPedido = b.status === 'Convertido';
  const number = b.number || b.id;
  const docTitle = `${isPedido ? 'Pedido' : 'Orçamento'} Nº ${number}`;

  const companyName = localStorage.getItem('mavic_companyName') || 'MAVIC Arquitetura e Engenharia';
  const companyDoc = localStorage.getItem('mavic_companyDoc') || '35060501841';
  const companyEmail = localStorage.getItem('mavic_companyEmail') || 'projetos.mavic@hotmail.com';
  const companyInsta = localStorage.getItem('mavic_companyInsta') || '@mavic.arquitetuta';
  const pixKey = localStorage.getItem('mavic_pixKey') || '';
  const pixName = localStorage.getItem('mavic_pixName') || '';
  const pixBank = localStorage.getItem('mavic_pixBank') || '';
  const providerName = companyName.startsWith('MAVIC') ? 'Victor Lourenço Pereira' : companyName;

  const cl = (typeof clients !== 'undefined' ? clients : []).find(x => (x.name || '').toLowerCase() === (b.client || '').toLowerCase());
  const clientPhone = cl && cl.phone ? formatPhone(cl.phone) : '';
  const clientEmail = cl && cl.email ? cl.email : '';

  const items = Array.isArray(b.items) ? b.items : [];
  const subtotal = items.reduce((s, x) => s + (parseFloat(x.price || 0) * parseInt(x.qty || 1)), 0);
  const discount = parseFloat(b.discount || 0) || 0;
  const total = Math.max(0, subtotal - discount);
  const validDays = orcPdfDaysBetween(b.date, b.validUntil);

  const [logo] = await Promise.all([orcPdfImage('brand/logo-horizontal.png', 800, true)]);

  const content = [];

  // ── Cabeçalho: logo + emissor ──
  const contact = [companyEmail, companyInsta].filter(Boolean).join('   ·   ');
  const docLine = typeof formatOrcDoc === 'function' ? formatOrcDoc(companyDoc) : companyDoc;
  content.push({
    columns: [
      logo ? { image: logo, width: 132 } : { text: 'MAVIC', font: 'Outfit', bold: true, fontSize: 20, color: C.accent },
      {
        width: '*',
        alignment: 'right',
        margin: [0, 4, 0, 0],
        stack: [
          { text: companyName, font: 'Outfit', bold: true, fontSize: 12.5 },
          contact ? { text: contact, color: C.mute, fontSize: 8, margin: [0, 3, 0, 0] } : null,
          docLine ? { text: docLine, color: C.mute, fontSize: 8, margin: [0, 2, 0, 0] } : null
        ].filter(Boolean)
      }
    ]
  });
  content.push({ canvas: [{ type: 'line', x1: 0, y1: 0, x2: 511, y2: 0, lineWidth: 0.7, lineColor: C.line }], margin: [0, 10, 0, 14] });

  // ── Título: projeto + número/datas ──
  const dateStack = [
    { text: docTitle, font: 'Outfit', bold: true, fontSize: 14, color: C.accent },
    { text: [{ text: 'Emissão  ', color: C.mute }, { text: orcPdfDate(b.date) || '—', font: 'JakartaSemi' }], fontSize: 8.5, margin: [0, 5, 0, 0] }
  ];
  if (!isPedido && b.validUntil) {
    dateStack.push({
      text: [{ text: 'Válido até  ', color: C.mute }, { text: orcPdfDate(b.validUntil), font: 'JakartaSemi' }, validDays ? { text: `  (${validDays} dias)`, color: C.mute } : ''],
      fontSize: 8.5, margin: [0, 2, 0, 0]
    });
  }
  content.push({
    columns: [
      {
        width: '*',
        stack: [
          orcPdfLabel(isPedido ? 'Confirmação de pedido' : 'Proposta comercial', { color: C.accent }),
          { text: b.title || 'Projeto', font: 'Outfit', bold: true, fontSize: 22, lineHeight: 1.05, margin: [0, 6, 0, 0] }
        ]
      },
      { width: 170, alignment: 'right', stack: dateStack }
    ],
    columnGap: 20
  });

  // ── Faixa com cliente / contato / tipo ──
  const infoCell = (label, lines) => ({
    stack: [orcPdfLabel(label), ...lines.filter(Boolean).map((t, i) => ({ text: t, fontSize: i === 0 ? 10 : 8.5, font: i === 0 ? 'JakartaSemi' : 'Jakarta', color: i === 0 ? C.ink : C.mute, margin: [0, i === 0 ? 4 : 1, 0, 0] }))],
    margin: [12, 10, 12, 10]
  });
  content.push({
    margin: [0, 12, 0, 14],
    table: {
      widths: ['*', '*', 120],
      body: [[
        infoCell('Cliente', [b.client || '—']),
        infoCell('Contato', [clientPhone || 'Não informado', clientEmail]),
        infoCell('Tipo de projeto', [b.projectType || 'Geral'])
      ]]
    },
    layout: {
      fillColor: () => C.soft,
      hLineWidth: () => 0,
      vLineWidth: (i) => (i === 1 || i === 2) ? 0.7 : 0,
      vLineColor: () => C.line,
      paddingLeft: () => 0, paddingRight: () => 0, paddingTop: () => 0, paddingBottom: () => 0
    }
  });

  // ── Itens ──
  const head = [
    orcPdfLabel('Serviço'),
    orcPdfLabel('Qtd', { alignment: 'center' }),
    orcPdfLabel('Valor unit.', { alignment: 'right' }),
    orcPdfLabel('Total', { alignment: 'right' })
  ];
  const rows = items.map(it => {
    let name = it.desc || '';
    let desc = it.note || '';
    if (!desc && name.includes(' - ')) { const i = name.indexOf(' - '); desc = name.slice(i + 3); name = name.slice(0, i); }
    else if (!desc && name.includes('\n')) { const i = name.indexOf('\n'); desc = name.slice(i + 1); name = name.slice(0, i); }
    const qty = parseInt(it.qty || 1);
    const price = parseFloat(it.price || 0);
    return [
      { stack: [{ text: name, font: 'JakartaSemi', fontSize: 10 }, desc ? { text: desc, color: C.mute, fontSize: 8.5, margin: [0, 2, 0, 0] } : null].filter(Boolean) },
      { text: String(qty), alignment: 'center', color: C.mute },
      { text: fmt(price), alignment: 'right', color: C.mute, noWrap: true },
      { text: fmt(price * qty), alignment: 'right', font: 'JakartaSemi', noWrap: true }
    ];
  });
  content.push({
    table: { headerRows: 1, dontBreakRows: true, widths: ['*', 34, 78, 82], body: [head, ...rows] },
    layout: {
      hLineWidth: (i, node) => (i === 0 ? 0 : i === 1 || i === node.table.body.length ? 0.8 : 0.5),
      hLineColor: (i) => (i === 1 ? C.line : C.line),
      vLineWidth: () => 0,
      paddingLeft: (i) => (i === 0 ? 0 : 6),
      paddingRight: (i, node) => (i === node.table.widths.length - 1 ? 0 : 6),
      paddingTop: (i) => (i === 0 ? 0 : 6),
      paddingBottom: (i) => (i === 0 ? 6 : 6)
    }
  });

  // ── Condições (à esquerda) + Totais (à direita) ──
  const totalRows = [];
  if (discount > 0) {
    totalRows.push([{ text: 'Subtotal', color: C.mute }, { text: fmt(subtotal), alignment: 'right' }]);
    totalRows.push([{ text: 'Desconto', color: C.mute }, { text: '− ' + fmt(discount), alignment: 'right' }]);
  }
  totalRows.push([
    { text: isPedido ? 'Total do pedido' : 'Total', font: 'JakartaSemi', margin: [0, 6, 0, 0] },
    { text: fmt(total), alignment: 'right', font: 'Outfit', bold: true, fontSize: 19, color: C.accent }
  ]);
  const totalsTable = {
    table: { widths: ['*', 'auto'], body: totalRows },
    layout: {
      hLineWidth: (i, node) => (i === node.table.body.length - 1 && node.table.body.length > 1 ? 0.8 : 0),
      hLineColor: () => C.line,
      vLineWidth: () => 0,
      paddingLeft: () => 0, paddingRight: () => 0,
      paddingTop: (i, node) => (i === node.table.body.length - 1 && node.table.body.length > 1 ? 8 : 2),
      paddingBottom: () => 2
    }
  };

  const cond = [];
  if (b.deadline) cond.push(['Prazo', b.deadline, '']);
  if (b.paymentTerms) cond.push(['Pagamento', b.paymentTerms, '']);
  if (b.showPix !== false && pixKey) cond.push(['Chave Pix', pixKey, [pixName, pixBank].filter(Boolean).join(' · ')]);
  const condBox = cond.length ? {
    table: {
      widths: ['*'],
      body: [[{
        stack: [orcPdfLabel('Condições', { margin: [0, 0, 0, 2] })].concat(cond.map(([lbl, val, sub]) => ({
          columns: [
            { width: 62, text: lbl, color: C.mute, fontSize: 8.5 },
            { width: '*', stack: [{ text: val, font: 'JakartaSemi', fontSize: 9 }, sub ? { text: sub, color: C.mute, fontSize: 7.5, margin: [0, 1, 0, 0] } : null].filter(Boolean) }
          ],
          margin: [0, 6, 0, 0]
        }))),
        margin: [12, 10, 12, 11]
      }]]
    },
    layout: { fillColor: () => C.soft, hLineWidth: () => 0, vLineWidth: () => 0, paddingLeft: () => 0, paddingRight: () => 0, paddingTop: () => 0, paddingBottom: () => 0 }
  } : { text: '' };

  content.push({
    unbreakable: true,
    margin: [0, 12, 0, 0],
    columns: [
      { width: '*', stack: [condBox] },
      { width: 186, stack: [totalsTable], margin: [0, cond.length ? 4 : 0, 0, 0] }
    ],
    columnGap: 26
  });

  const section = (label, body) => ({ stack: [orcPdfLabel(label, { margin: [0, 0, 0, 7] }), body], margin: [0, 20, 0, 0] });

  // ── Escopo (incluso / não incluso) e observações ──
  // Lado a lado quando cabem; observações longas vão para uma linha própria.
  const inc = orcPdfLines(b.scopeIn), exc = orcPdfLines(b.scopeOut), notes = orcPdfLines(b.notes);
  const listCol = (label, arr, color) => ({
    width: '*',
    stack: [
      orcPdfLabel(label, { margin: [0, 0, 0, 7] }),
      arr.length > 1
        ? { ul: arr.map(t => ({ text: t, margin: [0, 0, 0, 3] })), markerColor: color, fontSize: 9 }
        : { text: arr[0], fontSize: 9 }
    ]
  });
  const scopeCols = [];
  if (inc.length) scopeCols.push(listCol('Incluso', inc, C.accent));
  if (exc.length) scopeCols.push(listCol('Não incluso', exc, C.faint));
  const notesFit = notes.length && notes.length <= 5 && notes.every(t => t.length <= 90) && scopeCols.length < 3;
  if (notes.length && (notesFit || !scopeCols.length)) scopeCols.push(listCol('Observações', notes, C.faint));
  if (scopeCols.length) {
    content.push({ columns: scopeCols, columnGap: 24, margin: [0, 16, 0, 0], unbreakable: inc.length + exc.length + notes.length <= 16 });
  }
  if (notes.length && !notesFit && inc.length + exc.length > 0) {
    content.push({ stack: [listCol('Observações', notes, C.faint)], margin: [0, 18, 0, 0] });
  }

  // ── Assinaturas ──
  const sig = (name, role) => ({
    width: '*',
    stack: [
      { canvas: [{ type: 'line', x1: 0, y1: 0, x2: 220, y2: 0, lineWidth: 0.7, lineColor: C.faint }], margin: [0, 18, 0, 5] },
      { text: name, font: 'JakartaSemi', fontSize: 9.5 },
      { text: role, color: C.mute, fontSize: 8, margin: [0, 2, 0, 0] }
    ]
  });
  // Aceite feito pelo Portal do Cliente (só vale se o orçamento não mudou depois)
  const portalAcc = typeof getValidAcceptance === 'function' ? getValidAcceptance(b) : null;
  if (portalAcc) {
    const when = new Date(portalAcc.at);
    const whenTxt = `${when.toLocaleDateString('pt-BR')} às ${when.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' })}`;
    content.push({
      unbreakable: true,
      margin: [0, 18, 0, 0],
      stack: [
        orcPdfLabel('Aceite do cliente', { margin: [0, 0, 0, 6] }),
        {
          table: {
            widths: ['*'],
            body: [[{
              stack: [
                { text: [{ text: 'Aceito eletronicamente por ' }, { text: portalAcc.name, font: 'JakartaSemi' }, { text: ` em ${whenTxt}, pelo Portal do Cliente.` }], fontSize: 9.5 },
                { text: `O cliente declarou ter lido e concordado com os serviços, valores (${fmt(portalAcc.total || total)}) e condições desta proposta.`, color: C.mute, fontSize: 8, margin: [0, 3, 0, 0] }
              ],
              margin: [12, 10, 12, 10]
            }]]
          },
          layout: { fillColor: () => '#EEF6F0', hLineWidth: () => 0, vLineWidth: (i) => (i === 0 ? 2.5 : 0), vLineColor: () => '#3D8B5A', paddingLeft: () => 0, paddingRight: () => 0, paddingTop: () => 0, paddingBottom: () => 0 }
        },
        { columns: [{ width: '*', text: '' }, sig(providerName, 'Responsável técnico')], columnGap: 50 }
      ]
    });
  }

  const showAccept = b.showAccept === true && !isPedido && !portalAcc;  // opcional, escolhido no orçamento
  if (!portalAcc) content.push({
    unbreakable: true,
    margin: [0, 18, 0, 0],
    stack: [
      showAccept ? orcPdfLabel('Aceite', { margin: [0, 0, 0, 6] }) : null,
      showAccept ? {
        text: [
          { text: 'Para aprovar, assine abaixo ou responda a mensagem confirmando. ' },
          { text: 'Após o pagamento da entrada, iniciamos o projeto e você acompanha cada etapa pelo Portal do Cliente.', color: C.mute }
        ],
        fontSize: 8.8
      } : null,
      {
        columns: showAccept
          ? [sig(providerName, 'Responsável técnico'), sig(b.client || 'Cliente', 'Cliente, de acordo  ·  Data: ____/____/______')]
          : [{ width: '*', text: '' }, sig(providerName, 'Responsável técnico')],
        columnGap: 50
      }
    ].filter(Boolean)
  });

  // ── Anexos (página separada) ──
  const atts = Array.isArray(b.attachments) ? b.attachments : [];
  if (b.showAttachments === true && atts.length) {
    const imgs = await Promise.all(atts.filter(a => a.isImage).map(async a => ({ name: a.name, data: await orcPdfImage(a.url || a.data) })));
    const ok = imgs.filter(x => x.data);
    const files = atts.filter(a => !a.isImage);
    const block = [orcPdfLabel('Anexos e referências', { margin: [0, 0, 0, 12], pageBreak: 'before' })];
    if (ok.length) {
      const cells = ok.map(x => ({ stack: [{ image: x.data, fit: [248, 200] }, { text: x.name || '', color: C.mute, fontSize: 7.5, margin: [0, 4, 0, 0] }], margin: [0, 0, 0, 14] }));
      const body = [];
      for (let i = 0; i < cells.length; i += 2) body.push([cells[i], cells[i + 1] || { text: '' }]);
      block.push({ table: { widths: ['*', '*'], dontBreakRows: true, body }, layout: 'noBorders' });
    }
    if (files.length) {
      block.push({ ul: files.map(f => f.name || 'Arquivo'), markerColor: C.faint, fontSize: 9, margin: [0, 6, 0, 0] });
    }
    content.push({ stack: block });
  }

  const docDefinition = {
    pageSize: 'A4',
    pageMargins: [42, 40, 42, 52],
    info: { title: `${docTitle} — ${b.title || ''}`, author: companyName, subject: b.client || '' },
    defaultStyle: { font: 'Jakarta', fontSize: 9.5, color: C.ink, lineHeight: 1.22 },
    styles: { lbl: { font: 'JakartaSemi', fontSize: 6.8, color: C.mute, characterSpacing: 1.1 } },
    content,
    footer: (page, pages) => ({
      margin: [42, 16, 42, 0],
      columns: [
        { text: `${docTitle}  ·  ${b.client || ''}`, color: C.faint, fontSize: 7.5 },
        { text: `Página ${page} de ${pages}`, alignment: 'right', color: C.faint, fontSize: 7.5 }
      ]
    })
  };

  return new Promise((resolve, reject) => {
    try {
      pdfMake.createPdf(docDefinition, null, orcPdfFonts()).getBlob(resolve);
    } catch (e) { reject(e); }
  });
}

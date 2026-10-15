/* M3 – Minimal permissions presentation. Keeps the original input IDs, checked states and save handler. */
(function () {
  'use strict';

  const actions = [
    { key: 'visualizar', label: 'Visualizar', hint: 'Consultar informações' },
    { key: 'inserir', label: 'Inserir', hint: 'Criar registros' },
    { key: 'editar', label: 'Editar', hint: 'Alterar registros' },
    { key: 'excluir', label: 'Excluir', hint: 'Remover registros' }
  ];

  const css = [
    '#dlg-admin-permissoes.m3-perm-minimal{width:min(850px,96vw);border-radius:14px;overflow:hidden;}',
    '#dlg-admin-permissoes.m3-perm-minimal .m3-dialog-head{padding:17px 20px;align-items:flex-start;}',
    '#dlg-admin-permissoes.m3-perm-minimal .m3-dialog-head b{font-size:1.08rem;letter-spacing:-.015em;}',
    '#dlg-admin-permissoes.m3-perm-minimal .m3-dialog-head .muted{font-size:.77rem;margin-top:5px;line-height:1.45;}',
    '#dlg-admin-permissoes.m3-perm-minimal .m3-dialog-body{padding:15px 20px;max-height:min(68vh,650px);overflow:auto;}',
    '#dlg-admin-permissoes.m3-perm-minimal .m3-dialog-foot{padding:12px 20px;}',
    '#dlg-admin-permissoes .m3-perm-guide{font-size:.79rem;color:var(--muted);line-height:1.45;margin:0 0 10px;}',
    '#dlg-admin-permissoes .m3-perm-legend{display:flex;flex-wrap:wrap;gap:8px 15px;padding:12px 0 15px;border-bottom:1px solid var(--border);margin-bottom:15px;}',
    '#dlg-admin-permissoes .m3-perm-legend-item{display:flex;align-items:baseline;gap:5px;white-space:nowrap;}',
    '#dlg-admin-permissoes .m3-perm-legend-item strong{font-size:.76rem;font-weight:600;}',
    '#dlg-admin-permissoes .m3-perm-legend-item small{font-size:.71rem;color:var(--muted);}',
    '#dlg-admin-permissoes .m3-perm-sector{border:1px solid var(--border);border-radius:10px;margin-bottom:10px;overflow:hidden;background:transparent;}',
    '#dlg-admin-permissoes .m3-perm-sector summary{cursor:pointer;list-style:none;display:flex;align-items:center;justify-content:space-between;gap:14px;padding:12px 15px;font-size:.91rem;font-weight:600;}',
    '#dlg-admin-permissoes .m3-perm-sector summary::-webkit-details-marker{display:none;}',
    '#dlg-admin-permissoes .m3-perm-sector summary:hover{background:rgba(125,145,175,.06);}',
    '#dlg-admin-permissoes .m3-perm-sector summary:focus-visible{outline:2px solid #60a5fa;outline-offset:-3px;}',
    '#dlg-admin-permissoes .m3-perm-summary-meta{color:var(--muted);font-weight:400;font-size:.73rem;margin-left:auto;}',
    '#dlg-admin-permissoes .m3-perm-sector summary::after{content:"";display:block;width:7px;height:7px;border-bottom:1.7px solid var(--muted);border-right:1.7px solid var(--muted);transform:rotate(45deg);margin:0 3px 4px 2px;transition:transform .12s;}',
    '#dlg-admin-permissoes .m3-perm-sector[open] summary::after{transform:rotate(225deg);margin-top:5px;margin-bottom:0;}',
    '#dlg-admin-permissoes .m3-perm-sector[open] summary{border-bottom:1px solid var(--border);}',
    '#dlg-admin-permissoes .m3-perm-colhead,#dlg-admin-permissoes .m3-perm-row{display:grid;grid-template-columns:minmax(0,1fr) repeat(4,77px);align-items:center;gap:4px;}',
    '#dlg-admin-permissoes .m3-perm-colhead{padding:9px 13px 6px;font-size:.7rem;color:var(--muted);}',
    '#dlg-admin-permissoes .m3-perm-colhead span:not(:first-child){text-align:center;}',
    '#dlg-admin-permissoes .m3-perm-row{padding:10px 13px;min-height:46px;}',
    '#dlg-admin-permissoes .m3-perm-row+.m3-perm-row{border-top:1px solid var(--border);}',
    '#dlg-admin-permissoes .m3-perm-module{font-size:.82rem;font-weight:550;min-width:0;line-height:1.35;}',
    '#dlg-admin-permissoes .m3-perm-note{display:block;font-size:.7rem;color:var(--muted);font-weight:400;margin-top:3px;}',
    '#dlg-admin-permissoes .m3-perm-action{display:flex;align-items:center;justify-content:center;cursor:pointer;min-height:30px;}',
    '#dlg-admin-permissoes .m3-perm-action small{display:none;}',
    '#dlg-admin-permissoes .m3-perm-switch{position:relative;display:inline-block;width:32px;height:19px;}',
    '#dlg-admin-permissoes .m3-perm-switch input{position:absolute;inset:0;margin:0;width:100%;height:100%;opacity:0;cursor:pointer;z-index:1;}',
    '#dlg-admin-permissoes .m3-perm-track{position:absolute;inset:0;border:1px solid rgba(148,163,184,.42);border-radius:999px;background:rgba(100,116,139,.22);transition:background .15s,border-color .15s;}',
    '#dlg-admin-permissoes .m3-perm-track::after{content:"";position:absolute;top:3px;left:3px;width:11px;height:11px;background:#cbd5e1;border-radius:50%;transition:transform .15s,background .15s;}',
    '#dlg-admin-permissoes .m3-perm-switch input:checked+.m3-perm-track{background:#2563eb;border-color:#2563eb;}',
    '#dlg-admin-permissoes .m3-perm-switch input:checked+.m3-perm-track::after{background:white;transform:translateX(13px);}',
    '#dlg-admin-permissoes .m3-perm-switch input:focus-visible+.m3-perm-track{outline:2px solid #60a5fa;outline-offset:3px;}',
    '#dlg-admin-permissoes .m3-perm-switch input:disabled+.m3-perm-track{opacity:.5;}',
    '#dlg-admin-permissoes .m3-perm-switch:has(input:disabled){cursor:not-allowed;}',
    '#dlg-admin-permissoes .m3-perm-cancel{margin-right:3px;}',
    '@media(max-width:620px){',
    '#dlg-admin-permissoes.m3-perm-minimal .m3-dialog-body{padding:12px;}',
    '#dlg-admin-permissoes .m3-perm-legend{gap:6px 12px;}',
    '#dlg-admin-permissoes .m3-perm-colhead{display:none;}',
    '#dlg-admin-permissoes .m3-perm-row{grid-template-columns:repeat(4,minmax(0,1fr));row-gap:8px;padding:11px 12px;}',
    '#dlg-admin-permissoes .m3-perm-module{grid-column:1/-1;}',
    '#dlg-admin-permissoes .m3-perm-action{flex-direction:column;gap:4px;}',
    '#dlg-admin-permissoes .m3-perm-action small{display:block;font-size:.66rem;color:var(--muted);}',
    '#dlg-admin-permissoes .m3-perm-legend-item small{display:none;}',
    '}'
  ].join('\n');

  function enhance(doc) {
    const dialog = doc.getElementById('dlg-admin-permissoes');
    if (!dialog || !dialog.open || dialog.querySelector('.m3-permission-groups')) return;
    const body = dialog.querySelector('.m3-dialog-body');
    const rows = Array.from(body ? body.querySelectorAll('tbody tr') : []);
    if (!rows.length || rows.some(row => row.querySelectorAll('input[type="checkbox"]').length !== actions.length)) return;

    const panel = doc.createElement('div');
    panel.className = 'm3-permission-groups';
    const guide = doc.createElement('p');
    guide.className = 'm3-perm-guide';
    guide.textContent = 'Cada permissão é independente. As alterações só são aplicadas ao salvar.';
    panel.appendChild(guide);

    const legend = doc.createElement('div');
    legend.className = 'm3-perm-legend';
    for (const action of actions) {
      const item = doc.createElement('span');
      item.className = 'm3-perm-legend-item';
      const name = doc.createElement('strong');
      name.textContent = action.label;
      const hint = doc.createElement('small');
      hint.textContent = '— ' + action.hint;
      item.append(name, hint);
      legend.appendChild(item);
    }
    panel.appendChild(legend);

    const groups = new Map();
    for (const row of rows) {
      const originalLabel = row.cells[0].querySelector('b')?.textContent?.trim() || 'Módulo';
      const delimiter = originalLabel.indexOf(' — ');
      const sector = delimiter >= 0 ? originalLabel.slice(0, delimiter) : 'Outros';
      const moduleName = delimiter >= 0 ? originalLabel.slice(delimiter + 3) : originalLabel;
      let group = groups.get(sector);
      if (!group) {
        group = { sector, items: [] };
        groups.set(sector, group);
      }
      group.items.push({
        name: moduleName,
        note: row.cells[0].querySelector('.muted')?.textContent?.trim() || '',
        inputs: Array.from(row.querySelectorAll('input[type="checkbox"]'))
      });
    }

    for (const [sector, group] of groups) {
      const details = doc.createElement('details');
      details.className = 'm3-perm-sector';
      details.open = groups.size <= 2 || sector === 'Operacional' || sector === 'Estoque';
      const summary = doc.createElement('summary');
      const title = doc.createElement('span');
      title.textContent = sector;
      const count = doc.createElement('span');
      count.className = 'm3-perm-summary-meta';
      count.textContent = group.items.length + (group.items.length === 1 ? ' módulo' : ' módulos');
      summary.append(title, count);
      details.appendChild(summary);

      const heads = doc.createElement('div');
      heads.className = 'm3-perm-colhead';
      const blank = doc.createElement('span');
      heads.appendChild(blank);
      for (const action of actions) {
        const head = doc.createElement('span');
        head.textContent = action.label;
        heads.appendChild(head);
      }
      details.appendChild(heads);

      for (const item of group.items) {
        const moduleRow = doc.createElement('div');
        moduleRow.className = 'm3-perm-row';
        const name = doc.createElement('div');
        name.className = 'm3-perm-module';
        name.textContent = item.name;
        if (item.note) {
          const note = doc.createElement('small');
          note.className = 'm3-perm-note';
          note.textContent = item.note;
          name.appendChild(note);
        }
        moduleRow.appendChild(name);
        actions.forEach((action, i) => {
          const field = doc.createElement('label');
          field.className = 'm3-perm-action';
          field.title = action.label + ' — ' + action.hint + ' (' + item.name + ')';
          const mobileLabel = doc.createElement('small');
          mobileLabel.textContent = action.label;
          const control = doc.createElement('span');
          control.className = 'm3-perm-switch';
          const input = item.inputs[i];
          input.setAttribute('aria-label', action.label + ' — ' + item.name + ' (' + sector + ')');
          const track = doc.createElement('span');
          track.className = 'm3-perm-track';
          track.setAttribute('aria-hidden', 'true');
          control.append(input, track);
          field.append(mobileLabel, control);
          moduleRow.appendChild(field);
        });
        details.appendChild(moduleRow);
      }
      panel.appendChild(details);
    }

    dialog.classList.add('m3-perm-minimal');
    body.replaceChildren(panel);
    const footer = dialog.querySelector('.m3-dialog-foot');
    if (footer && !footer.querySelector('.m3-perm-cancel')) {
      const cancel = doc.createElement('button');
      cancel.type = 'button';
      cancel.className = 'icon m3-perm-cancel';
      cancel.textContent = 'Cancelar';
      cancel.addEventListener('click', () => dialog.close());
      footer.prepend(cancel);
    }
  }

  function install(frame) {
    let doc, win;
    try { doc = frame.contentDocument; win = frame.contentWindow; } catch (_) { return; }
    if (!doc?.body || typeof win?.abrirPermissoesUsuario !== 'function' || win.__m3PermissionsMinimalInstalled) return;
    win.__m3PermissionsMinimalInstalled = true;

    const style = doc.createElement('style');
    style.id = 'm3-permissions-minimal-style';
    style.textContent = css;
    doc.head.appendChild(style);

    const original = win.abrirPermissoesUsuario;
    win.abrirPermissoesUsuario = async function (...args) {
      const result = await original.apply(this, args);
      enhance(doc);
      return result;
    };

    if (typeof win.MutationObserver === 'function') {
      const observer = new win.MutationObserver(() => {
        const dialog = doc.getElementById('dlg-admin-permissoes');
        if (dialog?.open && !dialog.querySelector('.m3-permission-groups')) enhance(doc);
      });
      observer.observe(doc.body, { childList: true, subtree: true });
    }
    enhance(doc);
  }

  function ready() {
    const frame = document.getElementById('legacyFrame');
    if (!frame) return;
    frame.addEventListener('load', () => install(frame));
    install(frame);
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', ready, { once: true });
  else ready();
})();
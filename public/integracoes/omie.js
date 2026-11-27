let omieNotasCache = [];
let omieNotaAberta = '';
let omieNotasCarregando = false;

function omieDataLocalISO(date = new Date()) {
    const ano = date.getFullYear();
    const mes = String(date.getMonth() + 1).padStart(2, '0');
    const dia = String(date.getDate()).padStart(2, '0');
    return `${ano}-${mes}-${dia}`;
}

function omieDataBR(value) {
    if (!value) return 'Data não informada';
    const date = new Date(`${value}T00:00:00`);
    return Number.isNaN(date.getTime()) ? escapeHtmlCompra(value) : date.toLocaleDateString('pt-BR');
}

function omieTextoBusca(value) {
    return String(value ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().trim();
}

function omieDefinirPeriodoInicial() {
    const ate = document.getElementById('omieDataFinal');
    const de = document.getElementById('omieDataInicial');
    if (!ate || !de || ate.value) return;
    const hoje = new Date();
    ate.value = omieDataLocalISO(hoje);
    hoje.setDate(hoje.getDate() - 30);
    de.value = omieDataLocalISO(hoje);
}

function renderNotasOmie() {
    omieDefinirPeriodoInicial();
    const lista = document.getElementById('omieNotasLista');
    if (!lista) return;
    const consultar = document.getElementById('omieBuscarBtn');
    if (consultar) consultar.disabled = omieNotasCarregando;
    if (!omieNotasCache.length) {
        lista.innerHTML = '<div class="bg-slate-900 border border-slate-800 rounded-2xl p-8 text-center text-slate-500">Consulte as notas emitidas para exibir os documentos e itens.</div>';
        return;
    }
    lista.innerHTML = omieNotasCache.map(omieNotaCardHtml).join('');
}

function omieProjetoDaNota(note) {
    const projectId = note?.vinculo?.projeto_id;
    return (appData?.projetos || []).find((project) => String(project.id) === String(projectId));
}

function omieNotaCardHtml(note) {
    const key = String(note.chaveAcesso || '');
    const project = omieProjetoDaNota(note);
    const linked = !!note.vinculo;
    const status = note.vinculo?.status === 'estornada'
        ? '<span class="px-2 py-1 rounded-full bg-slate-800 text-slate-300 text-[10px] font-semibold">Estornada</span>'
        : note.cancelada
            ? '<span class="px-2 py-1 rounded-full bg-rose-500/15 text-rose-300 text-[10px] font-semibold">Cancelada no Omie</span>'
            : linked
                ? '<span class="px-2 py-1 rounded-full bg-emerald-500/15 text-emerald-300 text-[10px] font-semibold">Vinculada</span>'
                : '<span class="px-2 py-1 rounded-full bg-amber-500/15 text-amber-300 text-[10px] font-semibold">Pendente</span>';
    const heading = `NF-e ${note.numero || 'sem número'}${note.serie ? ` · Série ${note.serie}` : ''}`;
    const importAction = !linked && !note.cancelada && key.length === 44
        ? `<button type="button" onclick="toggleDetalheNotaOmie('${key}')" class="px-3 py-2 rounded-lg bg-sky-600 hover:bg-sky-500 text-white text-[11px] font-semibold">${omieNotaAberta === key ? 'Fechar itens' : 'Revisar e vincular'}</button>`
        : '';
    const reverseAction = linked && note.cancelada && note.vinculo?.status !== 'estornada' && currentIsAdmin
        ? `<button type="button" onclick="estornarNotaOmie('${key}')" class="px-3 py-2 rounded-lg bg-rose-700 hover:bg-rose-600 text-white text-[11px] font-semibold">Reverter saídas da nota cancelada</button>`
        : '';
    const details = omieNotaAberta === key && !linked && !note.cancelada ? omieNotaDetalheHtml(note) : '';
    return `<article class="bg-slate-900 border border-slate-800 rounded-2xl p-4 space-y-3">
        <div class="flex flex-wrap justify-between gap-3 items-start">
            <div><div class="font-semibold text-slate-100">${escapeHtmlCompra(heading)}</div>
                <div class="text-[11px] text-slate-400 mt-1">${escapeHtmlCompra(note.empresa)} · ${escapeHtmlCompra(omieDataBR(note.dataEmissao))}${note.cliente ? ` · ${escapeHtmlCompra(note.cliente)}` : ''}</div>
                <div class="text-[10px] text-slate-500 mt-1">${(note.itens || []).length} item(ns) · Chave ${escapeHtmlCompra(key || 'indisponível')}</div>
                ${linked ? `<div class="text-[11px] text-slate-400 mt-1">Projeto: ${escapeHtmlCompra(project?.nome || note.vinculo.projeto_id || 'Não localizado')}</div>` : ''}
            </div>
            <div class="flex flex-col items-end gap-2">${status}<div class="font-mono font-semibold text-slate-100">${formatarMoedaBRCompra(note.valorTotal || 0)}</div>${importAction}${reverseAction}</div>
        </div>
        ${details}
    </article>`;
}

function omieNotaDetalheHtml(note) {
    const key = String(note.chaveAcesso);
    const projects = (appData?.projetos || []).filter((project) => project.ativo !== false && project.empresa === note.empresa);
    const projectOptions = projects.map((project) => `<option value="${escapeHtmlCompra(project.id)}">${escapeHtmlCompra(project.codigo || '')} · ${escapeHtmlCompra(project.nome)}</option>`).join('');
    const rows = (note.itens || []).map((item) => `<tr class="border-t border-slate-800">
        <td class="py-2 pr-3 text-slate-300">${escapeHtmlCompra(item.descricao || 'Item sem descrição')}<div class="text-[10px] text-slate-500">${escapeHtmlCompra(item.codigo || '')}</div></td>
        <td class="py-2 px-2 text-right text-slate-300">${escapeHtmlCompra(item.quantidade)} ${escapeHtmlCompra(item.unidade || '')}</td>
        <td class="py-2 px-2 text-right text-slate-400">${formatarMoedaBRCompra(item.valorUnitario || 0)}</td>
        <td class="py-2 pl-2 text-right text-slate-300">${formatarMoedaBRCompra(item.valorTotal || 0)}</td>
        <td class="py-2 pl-3"><select id="omie-item-${key}-${item.lineIndex}" class="w-full min-w-48 bg-slate-950 border border-slate-700 rounded-lg px-2 py-1.5 text-[10px] text-slate-200" aria-label="Vínculo do item ${escapeHtmlCompra(item.descricao)}"><option value="">Escolha o item do contrato</option><option value="__ignore__">Registrar nota sem lançar quantidade</option></select></td>
    </tr>`).join('');
    const noProjects = projects.length ? '' : '<div class="text-xs text-amber-300 mt-2">Não há projetos ativos com empresa contratante correspondente a esta nota.</div>';
    const commit = currentIsAdmin
        ? `<button type="button" onclick="vincularNotaOmie('${key}')" class="px-4 py-2 rounded-xl bg-emerald-600 hover:bg-emerald-500 text-white text-xs font-semibold">Confirmar vínculo e lançar itens</button>`
        : '<p class="text-[11px] text-slate-500">Apenas administradores podem confirmar o vínculo.</p>';
    return `<div class="border-t border-slate-800 pt-3 space-y-3">
        <div class="grid md:grid-cols-[1fr_auto] gap-3 items-end"><label class="text-xs text-slate-400">Projeto / contrato<select id="omie-projeto-${key}" onchange="renderMapaItensOmie('${key}')" class="mt-1 w-full bg-slate-950 border border-slate-700 rounded-xl px-3 py-2 text-xs text-slate-200"><option value="">Selecione o projeto</option>${projectOptions}</select></label><div class="text-[10px] text-slate-500">Confira a empresa, o projeto e o destino de cada item.</div></div>
        ${noProjects}<div id="omie-mapa-${key}" class="overflow-x-auto"><table class="w-full text-[11px] text-left"><thead class="text-[10px] uppercase text-slate-500"><tr><th class="py-2 pr-3">Produto / descrição</th><th class="px-2 text-right">Quantidade</th><th class="px-2 text-right">Valor unit.</th><th class="pl-2 text-right">Total</th><th class="pl-3">Item do projeto</th></tr></thead><tbody>${rows}</tbody></table></div>
        <div class="flex flex-wrap items-center justify-between gap-3"><p class="text-[10px] text-slate-500">O valor total da NF-e ficará registrado. Itens vinculados reduzem o saldo contratual conforme as quantidades e registram preço unitário para apurar variações.</p>${commit}</div>
    </div>`;
}

function toggleDetalheNotaOmie(chave) {
    omieNotaAberta = omieNotaAberta === chave ? '' : chave;
    renderNotasOmie();
}

function renderMapaItensOmie(chave) {
    const note = omieNotasCache.find((item) => item.chaveAcesso === chave);
    const projectId = document.getElementById(`omie-projeto-${chave}`)?.value;
    const project = (appData?.projetos || []).find((item) => String(item.id) === String(projectId));
    if (!note || !project) return;
    (note.itens || []).forEach((line) => {
        const select = document.getElementById(`omie-item-${chave}-${line.lineIndex}`);
        if (!select) return;
        const prior = select.value;
        const exact = (project.itens || []).find((item) => omieTextoBusca(item.nome) === omieTextoBusca(line.descricao));
        const options = (project.itens || []).map((item) => `<option value="${escapeHtmlCompra(item.id)}">${escapeHtmlCompra(item.nome)} · ${escapeHtmlCompra(item.unidade || 'UN')}</option>`).join('');
        select.innerHTML = `<option value="">Escolha o item do contrato</option><option value="__ignore__">Registrar nota sem lançar quantidade</option>${options}`;
        if (prior && [...select.options].some((option) => option.value === prior)) select.value = prior;
        else if (exact) select.value = String(exact.id);
    });
}

async function chamarEdgeOmie(payload) {
    const bridge = m3BridgeAtual();
    if (!siteAuthenticated || !bridge?.omieNotas) throw new Error('Entre no M3 e aguarde a conexão com a nuvem para consultar o Omie.');
    let result;
    try {
        result = await bridge.omieNotas(payload);
    } catch (error) {
        let message = error?.message || 'Falha ao consultar o Omie.';
        try {
            const response = error?.context;
            const detail = response?.clone ? await response.clone().json() : await response?.json?.();
            if (detail?.error) message = detail.error;
        } catch (_) {}
        throw new Error(message);
    }
    if (result?.error) throw new Error(result.error);
    return result;
}

async function buscarNotasOmie() {
    if (omieNotasCarregando) return;
    const status = document.getElementById('omieNotasStatus');
    const empresa = document.getElementById('omieEmpresa')?.value || '';
    const dataInicial = document.getElementById('omieDataInicial')?.value || '';
    const dataFinal = document.getElementById('omieDataFinal')?.value || '';
    if (!dataInicial || !dataFinal) { showToast('Informe o período de emissão das notas.', 'warning'); return; }
    omieNotasCarregando = true;
    if (status) status.textContent = 'Consultando o Omie…';
    renderNotasOmie();
    try {
        const result = await chamarEdgeOmie({ acao: 'listar', empresa, dataInicial, dataFinal });
        omieNotasCache = Array.isArray(result.notas) ? result.notas : [];
        omieNotaAberta = '';
        if (status) status.textContent = `${omieNotasCache.length} NF-e localizada(s) para ${empresa}.${result.limiteAtingido ? ' A lista atingiu o limite; reduza o período para ver as demais.' : ''}`;
    } catch (error) {
        if (status) status.textContent = error?.message || 'Não foi possível consultar as notas do Omie.';
        omieNotasCache = [];
        showToast(error?.message || 'Não foi possível consultar as notas do Omie.', 'warning');
    } finally {
        omieNotasCarregando = false;
        renderNotasOmie();
    }
}

async function vincularNotaOmie(chave) {
    if (!currentIsAdmin) { showToast('Somente administradores podem vincular notas do Omie.', 'warning'); return; }
    const note = omieNotasCache.find((item) => item.chaveAcesso === chave);
    const projectId = document.getElementById(`omie-projeto-${chave}`)?.value || '';
    if (!note || !projectId) { showToast('Selecione o projeto que receberá esta nota.', 'warning'); return; }
    const mappings = (note.itens || []).map((line) => {
        const value = document.getElementById(`omie-item-${chave}-${line.lineIndex}`)?.value || '';
        return { lineIndex: line.lineIndex, itemId: value === '__ignore__' ? null : value };
    });
    if (mappings.some((mapping) => mapping.itemId === '')) {
        showToast('Escolha um item do contrato ou marque a linha para registrar sem lançar quantidade.', 'warning');
        return;
    }
    const project = (appData?.projetos || []).find((item) => String(item.id) === String(projectId));
    const projectLabel = project ? `${project.codigo} · ${project.nome}` : projectId;
    const confirma = confirm(`Vincular a NF-e ${note.numero} (${note.empresa}) ao projeto ${projectLabel}? Os itens selecionados serão lançados como saídas no saldo contratual.`);
    if (!confirma) return;
    try {
        await chamarEdgeOmie({ acao: 'vincular', empresa: note.empresa, chaveAcesso: chave, projetoId, mapeamento: mappings });
        await sincronizarProjetosM3({ silencioso: true, renderizar: false });
        note.vinculo = { status: 'vinculada', projeto_id: projectId };
        omieNotaAberta = '';
        renderNotasOmie();
        showToast(`NF-e ${note.numero} vinculada ao projeto.`, 'success');
    } catch (error) {
        showToast(error?.message || 'Não foi possível vincular a NF-e.', 'warning');
    }
}

async function estornarNotaOmie(chave) {
    if (!currentIsAdmin) return;
    const note = omieNotasCache.find((item) => item.chaveAcesso === chave);
    if (!note?.cancelada || !note.vinculo) return;
    if (!confirm(`O Omie informa que a NF-e ${note.numero} foi cancelada. Reverter as saídas que ela lançou no saldo contratual?`)) return;
    try {
        await chamarEdgeOmie({ acao: 'estornar', empresa: note.empresa, chaveAcesso: chave });
        await sincronizarProjetosM3({ silencioso: true, renderizar: false });
        note.vinculo.status = 'estornada';
        renderNotasOmie();
        showToast(`Movimentações da NF-e ${note.numero} estornadas.`, 'success');
    } catch (error) {
        showToast(error?.message || 'Não foi possível estornar a NF-e.', 'warning');
    }
}

omieDefinirPeriodoInicial();

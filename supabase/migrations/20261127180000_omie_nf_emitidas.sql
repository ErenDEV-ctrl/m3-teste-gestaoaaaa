create table if not exists public.m3_omie_notas (
  id uuid primary key default gen_random_uuid(),
  empresa text not null check (empresa in ('Palmácea', 'Uniserve')),
  chave_acesso text not null check (chave_acesso ~ '^[0-9]{44}$'),
  numero text not null,
  serie text not null default '',
  data_emissao date not null,
  cliente text not null default '',
  valor_total numeric(14,2) not null check (valor_total >= 0),
  itens jsonb not null default '[]'::jsonb check (jsonb_typeof(itens) = 'array'),
  mapeamento jsonb not null default '[]'::jsonb check (jsonb_typeof(mapeamento) = 'array'),
  status text not null default 'vinculada' check (status in ('vinculada', 'estornada')),
  projeto_id text not null references public.gdc_centros_custo(id) on delete restrict,
  contrato_id text not null references public.gdc_contratos(id) on delete restrict,
  movimentacao_ids text[] not null default '{}',
  criado_por uuid not null references auth.users(id),
  criado_em timestamptz not null default now(),
  estornada_em timestamptz,
  unique (empresa, chave_acesso)
);

create index if not exists m3_omie_notas_projeto_idx
  on public.m3_omie_notas (projeto_id, data_emissao desc);

alter table public.m3_omie_notas enable row level security;

grant select, insert, update on public.m3_omie_notas to authenticated;

drop policy if exists m3_omie_notas_select on public.m3_omie_notas;
create policy m3_omie_notas_select
  on public.m3_omie_notas for select to authenticated
  using (private.usuario_tem_permissao('contratos', 'visualizar'));

drop policy if exists m3_omie_notas_insert on public.m3_omie_notas;
create policy m3_omie_notas_insert
  on public.m3_omie_notas for insert to authenticated
  with check (
    private.usuario_tem_permissao('contratos', 'editar')
    and criado_por = auth.uid()
  );

drop policy if exists m3_omie_notas_update on public.m3_omie_notas;
create policy m3_omie_notas_update
  on public.m3_omie_notas for update to authenticated
  using (private.usuario_tem_permissao('contratos', 'editar'))
  with check (private.usuario_tem_permissao('contratos', 'editar'));

create or replace function public.m3_importar_nota_omie(
  p_nota jsonb,
  p_projeto_id text,
  p_mapeamento jsonb
) returns jsonb
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_usuario uuid := auth.uid();
  v_empresa text := p_nota->>'empresa';
  v_chave text := p_nota->>'chaveAcesso';
  v_contrato_id text;
  v_nota_id uuid;
  v_mov_ids text[] := '{}';
  v_total integer;
  v_idx integer;
  v_item jsonb;
  v_map jsonb;
  v_item_id text;
  v_quantidade numeric;
  v_valor_unitario numeric;
  v_mov_id text;
begin
  if v_usuario is null
    or not private.usuario_tem_permissao('contratos', 'editar')
    or not private.usuario_tem_permissao('movimentacao', 'inserir') then
    raise exception 'Sem permissão para vincular notas fiscais a contratos';
  end if;

  if v_empresa not in ('Palmácea', 'Uniserve')
    or v_chave !~ '^[0-9]{44}$'
    or jsonb_typeof(p_nota->'itens') <> 'array'
    or jsonb_typeof(p_mapeamento) <> 'array' then
    raise exception 'Dados da nota fiscal inválidos';
  end if;

  select c.id into v_contrato_id
    from public.gdc_centros_custo p
    join public.gdc_contratos c on c.id = p.contrato_id
   where p.id = p_projeto_id
     and p.ativo
     and c.ativo
     and c.empresa = v_empresa;
  if v_contrato_id is null then
    raise exception 'O projeto precisa estar ativo e vinculado a um contrato da mesma empresa da nota';
  end if;

  v_total := jsonb_array_length(p_nota->'itens');
  if v_total <> jsonb_array_length(p_mapeamento) then
    raise exception 'Revise o vínculo de todos os itens da nota';
  end if;

  insert into public.m3_omie_notas (
    empresa, chave_acesso, numero, serie, data_emissao, cliente, valor_total,
    itens, mapeamento, projeto_id, contrato_id, criado_por
  ) values (
    v_empresa, v_chave, coalesce(p_nota->>'numero', ''),
    coalesce(p_nota->>'serie', ''), (p_nota->>'dataEmissao')::date,
    coalesce(p_nota->>'cliente', ''), (p_nota->>'valorTotal')::numeric,
    p_nota->'itens', p_mapeamento, p_projeto_id, v_contrato_id, v_usuario
  ) on conflict (empresa, chave_acesso) do nothing
  returning id into v_nota_id;

  if v_nota_id is null then
    raise exception 'Esta nota fiscal já foi vinculada anteriormente';
  end if;

  if v_total > 0 then
  for v_idx in 0..(v_total - 1) loop
    v_item := p_nota->'itens'->v_idx;
    v_map := p_mapeamento->v_idx;
    if (v_map->>'lineIndex')::integer <> v_idx then
      raise exception 'A ordem dos itens da nota mudou; atualize a lista antes de vincular';
    end if;

    v_item_id := nullif(v_map->>'itemId', '');
    if v_item_id is null then
      continue;
    end if;

    v_quantidade := coalesce((v_item->>'quantidade')::numeric, 0);
    v_valor_unitario := coalesce((v_item->>'valorUnitario')::numeric, 0);
    if v_quantidade <= 0 or v_valor_unitario < 0 then
      raise exception 'Quantidade ou valor inválido no item %', v_idx + 1;
    end if;

    if not exists (
      select 1 from public.gdc_itens_centro i
       where i.centro_id = p_projeto_id and i.item_id = v_item_id
    ) then
      raise exception 'Um dos itens selecionados não pertence ao projeto escolhido';
    end if;

    v_mov_id := 'OMIE-' || v_chave || '-' || v_idx::text;
    insert into public.gdc_lancamentos (
      id, centro_id, item_id, tipo, quantidade, valor_unitario, data,
      retirado_por, numero_nota_fiscal
    ) values (
      v_mov_id, p_projeto_id, v_item_id, 'saida', v_quantidade,
      v_valor_unitario, (p_nota->>'dataEmissao')::date,
      'NF-e Omie ' || coalesce(p_nota->>'numero', ''),
      coalesce(p_nota->>'numero', '')
    );
    v_mov_ids := array_append(v_mov_ids, v_mov_id);
  end loop;
  end if;

  update public.m3_omie_notas set movimentacao_ids = v_mov_ids where id = v_nota_id;
  return jsonb_build_object('id', v_nota_id, 'status', 'vinculada', 'movimentacoes', cardinality(v_mov_ids));
end;
$function$;

create or replace function public.m3_estornar_nota_omie(
  p_empresa text,
  p_chave_acesso text
) returns jsonb
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_nota public.m3_omie_notas%rowtype;
begin
  if auth.uid() is null
    or not private.usuario_tem_permissao('contratos', 'editar')
    or not private.usuario_tem_permissao('movimentacao', 'excluir') then
    raise exception 'Sem permissão para estornar a nota fiscal';
  end if;

  select * into v_nota from public.m3_omie_notas
   where empresa = p_empresa and chave_acesso = p_chave_acesso
   for update;
  if not found then raise exception 'Nota vinculada não encontrada'; end if;
  if v_nota.status = 'estornada' then
    return jsonb_build_object('id', v_nota.id, 'status', 'estornada', 'jaEstornada', true);
  end if;

  delete from public.gdc_lancamentos where id = any(v_nota.movimentacao_ids);
  update public.m3_omie_notas
     set status = 'estornada', estornada_em = now()
   where id = v_nota.id;
  return jsonb_build_object('id', v_nota.id, 'status', 'estornada');
end;
$function$;

revoke all on function public.m3_importar_nota_omie(jsonb, text, jsonb) from public, anon;
grant execute on function public.m3_importar_nota_omie(jsonb, text, jsonb) to authenticated;
revoke all on function public.m3_estornar_nota_omie(text, text) from public, anon;
grant execute on function public.m3_estornar_nota_omie(text, text) to authenticated;

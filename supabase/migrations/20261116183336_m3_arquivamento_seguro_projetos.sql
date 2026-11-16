-- Arquivamento seguro de contratos e projetos.
-- Mantem os registros relacionados para preservar compras, conferencias,
-- movimentacoes, auditoria e historicos operacionais.

alter table public.gdc_contratos
  add column if not exists ativo boolean not null default true;

alter table public.gdc_centros_custo
  add column if not exists ativo boolean not null default true;

comment on column public.gdc_contratos.ativo is
  'Indica se o contrato está ativo nas operações. Contratos arquivados preservam seu histórico.';

comment on column public.gdc_centros_custo.ativo is
  'Indica se o projeto/centro de custo está ativo nas operações. Projetos arquivados preservam seus vínculos e histórico.';

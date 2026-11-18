alter table public.gdc_contratos
  add column if not exists empresa text;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'gdc_contratos_empresa_check'
      and conrelid = 'public.gdc_contratos'::regclass
  ) then
    alter table public.gdc_contratos
      add constraint gdc_contratos_empresa_check
      check (empresa is null or empresa in ('Palmácea', 'Uniserve'));
  end if;
end $$;

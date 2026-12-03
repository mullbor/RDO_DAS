-- =====================================================================
-- Relatório diário de obra - Implantação DAS
-- Banco de dados (Supabase / PostgreSQL)
-- © 2026 Marcelo F. Müller Borba. Todos os direitos reservados.
--
-- Como usar: no painel do Supabase, abra "SQL Editor", cole este arquivo
-- inteiro e clique em "Run". Pode rodar de novo sem perder dados.
-- =====================================================================

-- ---------- perfis (uma linha por pessoa que já entrou no app) ----------
create table if not exists public.perfis (
  id         uuid primary key references auth.users(id) on delete cascade,
  nome       text,
  email      text,
  apelido    text,
  papel      text not null default 'executor' check (papel in ('gestor','executor')),
  dono       boolean not null default false,
  ativo      boolean not null default true,
  criado_em  timestamptz not null default now()
);

-- ---------- ajustes (ex.: domínio de e-mail da empresa) ----------
create table if not exists public.ajustes (
  chave text primary key,
  valor text
);

-- ---------- sites (obras) ----------
create table if not exists public.obras (
  id             text primary key,
  dados          jsonb not null,
  executores     uuid[] not null default '{}',
  atualizado_em  timestamptz not null default now(),
  atualizado_por uuid default auth.uid()
);

-- ---------- RDOs ----------
create table if not exists public.rdos (
  id             text primary key,
  obra_id        text not null,
  autor          uuid,
  status         text not null default 'rascunho',
  dados          jsonb not null,
  atualizado_em  timestamptz not null default now(),
  atualizado_por uuid default auth.uid()
);
create index if not exists rdos_obra_idx on public.rdos(obra_id);

-- ---------- histórico (quem mudou o quê e quando) ----------
create table if not exists public.historico (
  id      bigint generated always as identity primary key,
  tabela  text not null,
  reg_id  text not null,
  acao    text not null,
  quem    uuid default auth.uid(),
  quando  timestamptz not null default now(),
  antes   jsonb,
  depois  jsonb
);

-- ---------- funções de apoio ----------
create or replace function public.eu_ativo() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from perfis where id = auth.uid() and ativo)
$$;

create or replace function public.eh_gestor() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from perfis where id = auth.uid() and ativo and (papel = 'gestor' or dono))
$$;

create or replace function public.vejo_obra(oid text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.eh_gestor() or exists(
    select 1 from obras o where o.id = oid and auth.uid() = any(o.executores) and public.eu_ativo())
$$;

-- cria o perfil no primeiro login; a primeira pessoa vira dona e gestora
create or replace function public.novo_usuario() returns trigger
language plpgsql security definer set search_path = public as $$
declare primeiro boolean; dom text;
begin
  select lower(trim(leading '@' from valor)) into dom from ajustes where chave = 'dominio';
  if coalesce(dom,'') <> '' and lower(coalesce(new.email,'')) not like '%@' || dom then
    raise exception 'Somente contas @% podem entrar neste app', dom;
  end if;
  perform pg_advisory_xact_lock(4242);
  select not exists(select 1 from perfis) into primeiro;
  insert into perfis(id, nome, email, papel, dono)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name', split_part(new.email,'@',1)),
    new.email,
    case when primeiro then 'gestor' else 'executor' end,
    primeiro
  )
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists ao_criar_usuario on auth.users;
create trigger ao_criar_usuario after insert on auth.users
  for each row execute function public.novo_usuario();

-- ninguém muda o próprio papel, o dono nem o status de ativo, exceto um gestor
create or replace function public.proteger_perfil() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.dono is distinct from old.dono then
    raise exception 'O dono do app não pode ser alterado por aqui';
  end if;
  if old.dono and (new.papel <> 'gestor' or not new.ativo) then
    raise exception 'O dono do app continua sempre gestor e ativo';
  end if;
  if (new.papel is distinct from old.papel or new.ativo is distinct from old.ativo)
     and not public.eh_gestor() then
    raise exception 'Só um gestor pode mudar papéis ou desativar pessoas';
  end if;
  return new;
end $$;

drop trigger if exists perfis_protecao on public.perfis;
create trigger perfis_protecao before update on public.perfis
  for each row execute function public.proteger_perfil();

-- RDO finalizado: só gestor reabre/edita; autor e obra não mudam
create or replace function public.proteger_rdo() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' then
    if not public.eh_gestor() and new.autor is distinct from old.autor then
      raise exception 'O autor do RDO não pode ser trocado';
    end if;
  end if;
  new.atualizado_em := now();
  new.atualizado_por := auth.uid();
  return new;
end $$;

drop trigger if exists rdos_protecao on public.rdos;
create trigger rdos_protecao before insert or update on public.rdos
  for each row execute function public.proteger_rdo();

create or replace function public.carimbar() returns trigger
language plpgsql as $$
begin
  new.atualizado_em := now();
  new.atualizado_por := auth.uid();
  return new;
end $$;

drop trigger if exists obras_carimbo on public.obras;
create trigger obras_carimbo before insert or update on public.obras
  for each row execute function public.carimbar();

create or replace function public.registrar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into historico(tabela, reg_id, acao, antes, depois)
  values (
    tg_table_name,
    coalesce(new.id, old.id)::text,
    lower(tg_op),
    case when tg_op <> 'INSERT' then to_jsonb(old) end,
    case when tg_op <> 'DELETE' then to_jsonb(new) end
  );
  return null;
end $$;

drop trigger if exists obras_hist on public.obras;
create trigger obras_hist after insert or update or delete on public.obras
  for each row execute function public.registrar();
drop trigger if exists rdos_hist on public.rdos;
create trigger rdos_hist after insert or update or delete on public.rdos
  for each row execute function public.registrar();
drop trigger if exists perfis_hist on public.perfis;
create trigger perfis_hist after update or delete on public.perfis
  for each row execute function public.registrar();

-- ---------- regras de acesso (Row Level Security) ----------
alter table public.perfis    enable row level security;
alter table public.obras     enable row level security;
alter table public.rdos      enable row level security;
alter table public.historico enable row level security;
alter table public.ajustes   enable row level security;

drop policy if exists perfis_ler on public.perfis;
create policy perfis_ler on public.perfis for select to authenticated
  using (id = auth.uid() or public.eu_ativo());
drop policy if exists perfis_editar on public.perfis;
create policy perfis_editar on public.perfis for update to authenticated
  using (public.eh_gestor()) with check (public.eh_gestor());

drop policy if exists obras_ler on public.obras;
create policy obras_ler on public.obras for select to authenticated
  using (public.vejo_obra(id));
drop policy if exists obras_criar on public.obras;
create policy obras_criar on public.obras for insert to authenticated
  with check (public.eh_gestor());
drop policy if exists obras_editar on public.obras;
create policy obras_editar on public.obras for update to authenticated
  using (public.eh_gestor()) with check (public.eh_gestor());
drop policy if exists obras_apagar on public.obras;
create policy obras_apagar on public.obras for delete to authenticated
  using (public.eh_gestor());

drop policy if exists rdos_ler on public.rdos;
create policy rdos_ler on public.rdos for select to authenticated
  using (public.vejo_obra(obra_id));
drop policy if exists rdos_criar on public.rdos;
create policy rdos_criar on public.rdos for insert to authenticated
  with check (public.eh_gestor() or (autor = auth.uid() and public.vejo_obra(obra_id)));
drop policy if exists rdos_editar on public.rdos;
create policy rdos_editar on public.rdos for update to authenticated
  using (public.eh_gestor() or (autor = auth.uid() and status <> 'finalizado' and public.vejo_obra(obra_id)))
  with check (public.eh_gestor() or (autor = auth.uid() and public.vejo_obra(obra_id)));
drop policy if exists rdos_apagar on public.rdos;
create policy rdos_apagar on public.rdos for delete to authenticated
  using (public.eh_gestor() or (autor = auth.uid() and status <> 'finalizado'));

drop policy if exists historico_ler on public.historico;
create policy historico_ler on public.historico for select to authenticated
  using (public.eh_gestor());

-- ---------- fotos (Storage) ----------
insert into storage.buckets (id, name, public)
values ('fotos', 'fotos', false)
on conflict (id) do nothing;

drop policy if exists fotos_ler on storage.objects;
create policy fotos_ler on storage.objects for select to authenticated
  using (bucket_id = 'fotos' and public.eu_ativo() and (
    public.eh_gestor()
    or owner_id = auth.uid()::text
    or exists(select 1 from public.rdos r where r.id = split_part(name, '/', 1) and public.vejo_obra(r.obra_id))
  ));
drop policy if exists fotos_enviar on storage.objects;
create policy fotos_enviar on storage.objects for insert to authenticated
  with check (bucket_id = 'fotos' and public.eu_ativo());
drop policy if exists fotos_apagar on storage.objects;
create policy fotos_apagar on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and (public.eh_gestor() or owner_id = auth.uid()::text));

-- ---------- permissões das tabelas ----------
grant usage on schema public to authenticated;
grant select, update on public.perfis to authenticated;
grant select, insert, update, delete on public.obras, public.rdos to authenticated;
grant select on public.historico to authenticated;
revoke all on public.perfis, public.obras, public.rdos, public.historico, public.ajustes from anon, authenticated;
grant select, update on public.perfis to authenticated;
grant select, insert, update, delete on public.obras, public.rdos to authenticated;
grant select on public.historico to authenticated;

-- ---------- domínio da empresa ----------
-- Troque pelo domínio dos e-mails da empresa (ex.: empresa.com.br).
-- Contas de outros domínios ficam bloqueadas já no servidor.
-- insert into public.ajustes values ('dominio', 'empresa.com.br')
--   on conflict (chave) do update set valor = excluded.valor;

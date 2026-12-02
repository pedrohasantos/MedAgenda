-- =====================================================================
-- MedAgenda - esquema do banco (rodar em um projeto Supabase VAZIO)
-- Ordem: extensão -> tipos -> tabelas -> restrição -> índices
--        -> funções -> trigger -> RLS/policies -> permissões
-- Depois rode o 02_extras.sql (bucket de fotos e dados iniciais).
-- =====================================================================

create extension if not exists btree_gist;

-- ---------------------------------------------------------------------
-- TIPOS
-- ---------------------------------------------------------------------
create type public.papel_usuario as enum ('cliente', 'admin');
create type public.status_consulta as enum ('agendada', 'confirmada', 'realizada', 'cancelada', 'faltou');

-- ---------------------------------------------------------------------
-- TABELAS
-- ---------------------------------------------------------------------
create table public.especialidade (
  id bigint generated always as identity not null,
  nome character varying not null unique,
  icone character varying,
  constraint especialidade_pkey primary key (id)
);

create table public.consultorio (
  id bigint generated always as identity not null,
  nome character varying not null,
  logradouro character varying,
  numero character varying,
  bairro character varying,
  cidade character varying,
  uf character(2),
  cep character varying,
  foto_path character varying,
  ativo boolean not null default true,
  created_at timestamp with time zone not null default now(),
  endereco character varying,
  descricao text,
  constraint consultorio_pkey primary key (id)
);

create table public.profissional (
  id bigint generated always as identity not null,
  nome character varying not null,
  crm_numero character varying,
  crm_uf character(2),
  foto_path character varying,
  ativo boolean not null default true,
  created_at timestamp with time zone not null default now(),
  constraint profissional_pkey primary key (id)
);

create table public.cliente (
  id bigint generated always as identity not null,
  user_id uuid unique,
  nome character varying not null,
  data_nascimento date,
  cpf character varying unique,
  email character varying unique,
  telefone character varying,
  logradouro character varying,
  numero character varying,
  bairro character varying,
  cidade character varying,
  uf character(2),
  cep character varying,
  foto_path character varying,
  ativo boolean not null default true,
  created_at timestamp with time zone not null default now(),
  endereco character varying,
  constraint cliente_pkey primary key (id),
  constraint cliente_user_id_fkey foreign key (user_id) references auth.users(id)
);

create table public.profissional_especialidade (
  profissional_id bigint not null,
  especialidade_id bigint not null,
  constraint profissional_especialidade_pkey primary key (profissional_id, especialidade_id),
  constraint profissional_especialidade_profissional_id_fkey
    foreign key (profissional_id) references public.profissional(id),
  constraint profissional_especialidade_especialidade_id_fkey
    foreign key (especialidade_id) references public.especialidade(id)
);

create table public.profissional_consultorio (
  profissional_id bigint not null,
  consultorio_id bigint not null,
  constraint profissional_consultorio_pkey primary key (profissional_id, consultorio_id),
  constraint profissional_consultorio_profissional_id_fkey
    foreign key (profissional_id) references public.profissional(id),
  constraint profissional_consultorio_consultorio_id_fkey
    foreign key (consultorio_id) references public.consultorio(id)
);

create table public.consulta (
  id bigint generated always as identity not null,
  cliente_id bigint not null,
  profissional_id bigint not null,
  consultorio_id bigint not null,
  especialidade_id bigint,
  inicio timestamp with time zone not null,
  fim timestamp with time zone not null,
  status public.status_consulta not null default 'agendada',
  observacoes text,
  created_at timestamp with time zone not null default now(),
  constraint consulta_pkey primary key (id),
  constraint consulta_cliente_id_fkey
    foreign key (cliente_id) references public.cliente(id),
  constraint consulta_especialidade_id_fkey
    foreign key (especialidade_id) references public.especialidade(id),
  -- o profissional precisa atender na unidade escolhida (chave composta)
  constraint consulta_profissional_id_consultorio_id_fkey
    foreign key (profissional_id, consultorio_id)
    references public.profissional_consultorio(profissional_id, consultorio_id),
  constraint consulta_profissional_fkey
    foreign key (profissional_id) references public.profissional(id),
  constraint consulta_consultorio_fkey
    foreign key (consultorio_id) references public.consultorio(id)
);

create table public.perfil (
  user_id uuid not null,
  papel public.papel_usuario not null default 'cliente',
  constraint perfil_pkey primary key (user_id),
  constraint perfil_user_id_fkey
    foreign key (user_id) references auth.users(id) on delete cascade
);

create table public.horario_atendimento (
  id bigint generated always as identity not null,
  profissional_id bigint not null,
  consultorio_id bigint not null,
  dia_semana smallint not null check (dia_semana >= 0 and dia_semana <= 6),
  hora_inicio time without time zone not null,
  hora_fim time without time zone not null,
  duracao_min smallint not null default 30 check (duracao_min > 0),
  constraint horario_atendimento_pkey primary key (id),
  constraint horario_atendimento_hora_check check (hora_fim > hora_inicio),
  constraint horario_atendimento_profissional_id_consultorio_id_fkey
    foreign key (profissional_id, consultorio_id)
    references public.profissional_consultorio(profissional_id, consultorio_id)
    on delete cascade
);

-- ---------------------------------------------------------------------
-- RESTRIÇÃO: impede duas consultas sobrepostas para o mesmo profissional
-- ---------------------------------------------------------------------
alter table public.consulta
  add constraint sem_conflito_profissional
  exclude using gist (
    profissional_id with =,
    tstzrange(inicio, fim) with &&
  ) where (status <> 'cancelada');

-- ---------------------------------------------------------------------
-- ÍNDICES
-- ---------------------------------------------------------------------
create index horario_atendimento_idx
  on public.horario_atendimento using btree (profissional_id, consultorio_id, dia_semana);
create index consulta_cliente_id_inicio_idx
  on public.consulta using btree (cliente_id, inicio);
create index consulta_profissional_id_inicio_idx
  on public.consulta using btree (profissional_id, inicio);
create index consulta_consultorio_id_inicio_idx
  on public.consulta using btree (consultorio_id, inicio);

-- ---------------------------------------------------------------------
-- FUNÇÕES
-- ---------------------------------------------------------------------
create or replace function public.eh_admin()
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select exists (
    select 1 from public.perfil
    where user_id = (select auth.uid()) and papel = 'admin'
  );
$function$;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  insert into public.perfil (user_id) values (new.id) on conflict do nothing;

  insert into public.cliente (user_id, nome, email, cpf, data_nascimento, endereco)
  values (
    new.id,
    coalesce(nullif(m->>'nome', ''), 'Sem nome'),
    new.email,
    nullif(m->>'cpf', ''),
    nullif(m->>'data_nascimento', '')::date,
    nullif(m->>'endereco', '')
  );
  return new;
end;
$function$;

create or replace function public.dias_atendimento(p_profissional bigint, p_consultorio bigint)
returns setof smallint
language sql
stable
security definer
set search_path to ''
as $function$
  select distinct dia_semana from public.horario_atendimento
  where profissional_id = p_profissional and consultorio_id = p_consultorio
  order by 1;
$function$;

create or replace function public.horarios_disponiveis(p_profissional bigint, p_consultorio bigint, p_data date)
returns table(inicio timestamp with time zone, fim timestamp with time zone)
language sql
stable
security definer
set search_path to ''
as $function$
  select s.ini, s.ini + make_interval(mins => h.duracao_min)
  from public.horario_atendimento h
  cross join lateral generate_series(
    (p_data + h.hora_inicio) at time zone 'America/Sao_Paulo',
    (p_data + h.hora_fim - make_interval(mins => h.duracao_min)) at time zone 'America/Sao_Paulo',
    make_interval(mins => h.duracao_min)
  ) as s(ini)
  where h.profissional_id = p_profissional
    and h.consultorio_id  = p_consultorio
    and h.dia_semana      = extract(dow from p_data)::int
    and s.ini > now()
    and not exists (
      select 1 from public.consulta c
      where c.profissional_id = p_profissional
        and c.status <> 'cancelada'
        and tstzrange(c.inicio, c.fim)
            && tstzrange(s.ini, s.ini + make_interval(mins => h.duracao_min))
    )
  order by 1;
$function$;

create or replace function public.agendar_consulta(
  p_profissional bigint,
  p_consultorio bigint,
  p_inicio timestamp with time zone,
  p_especialidade bigint default null::bigint,
  p_observacoes text default null::text
)
returns bigint
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_cliente bigint;
  v_fim timestamptz;
  v_id bigint;
begin
  select id into v_cliente from public.cliente
   where user_id = (select auth.uid()) and ativo;
  if v_cliente is null then raise exception 'Cliente não encontrado'; end if;

  -- limite simples contra abuso
  if (select count(*) from public.cliente c
        join public.consulta k on k.cliente_id = c.id
       where c.id = v_cliente and k.inicio > now()
         and k.status in ('agendada', 'confirmada')) >= 10 then
    raise exception 'Limite de consultas futuras atingido';
  end if;

  select d.fim into v_fim
    from public.horarios_disponiveis(
           p_profissional, p_consultorio,
           (p_inicio at time zone 'America/Sao_Paulo')::date) d
   where d.inicio = p_inicio;
  if v_fim is null then raise exception 'Horário indisponível'; end if;

  begin
    insert into public.consulta
      (cliente_id, profissional_id, consultorio_id, especialidade_id,
       inicio, fim, observacoes)
    values
      (v_cliente, p_profissional, p_consultorio, p_especialidade,
       p_inicio, v_fim, p_observacoes)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'Horário indisponível';
  end;

  return v_id;
end;
$function$;

create or replace function public.cancelar_consulta(p_id bigint)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare v_linhas int;
begin
  update public.consulta k
     set status = 'cancelada'
   where k.id = p_id
     and k.status in ('agendada', 'confirmada')
     and (
       public.eh_admin()
       or k.cliente_id in (select id from public.cliente where user_id = (select auth.uid()))
     );
  get diagnostics v_linhas = row_count;
  if v_linhas = 0 then raise exception 'Consulta não encontrada ou não pode ser cancelada'; end if;
end;
$function$;

create or replace function public.cadastrar_profissional(
  p_nome text,
  p_crm_numero text,
  p_crm_uf character,
  p_especialidade_id bigint,
  p_consultorio_id bigint,
  p_foto_path text default null::text,
  p_horarios jsonb default '[]'::jsonb
)
returns bigint
language plpgsql
security definer
set search_path to ''
as $function$
declare v_id bigint;
begin
  if not public.eh_admin() then raise exception 'Sem permissão'; end if;

  insert into public.profissional (nome, crm_numero, crm_uf, foto_path)
  values (p_nome, p_crm_numero, p_crm_uf, p_foto_path)
  returning id into v_id;

  insert into public.profissional_especialidade (profissional_id, especialidade_id)
  values (v_id, p_especialidade_id);

  insert into public.profissional_consultorio (profissional_id, consultorio_id)
  values (v_id, p_consultorio_id);

  insert into public.horario_atendimento
    (profissional_id, consultorio_id, dia_semana, hora_inicio, hora_fim, duracao_min)
  select v_id, p_consultorio_id, h.dia_semana, h.hora_inicio, h.hora_fim,
         coalesce(h.duracao_min, 30)
  from jsonb_to_recordset(p_horarios)
       as h(dia_semana smallint, hora_inicio time, hora_fim time, duracao_min smallint);

  return v_id;
end;
$function$;

create or replace function public.atualizar_profissional(
  p_id bigint,
  p_nome text,
  p_crm_numero text,
  p_crm_uf character,
  p_especialidade_id bigint,
  p_consultorio_id bigint,
  p_foto_path text default null::text,
  p_horarios jsonb default '[]'::jsonb
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not public.eh_admin() then raise exception 'Sem permissão'; end if;

  update public.profissional
     set nome = p_nome, crm_numero = p_crm_numero, crm_uf = p_crm_uf, foto_path = p_foto_path
   where id = p_id;
  if not found then raise exception 'Profissional não encontrado'; end if;

  if not exists (
    select 1 from public.profissional_consultorio
    where profissional_id = p_id and consultorio_id = p_consultorio_id
  ) then
    raise exception 'Vínculo do profissional com a unidade não encontrado';
  end if;

  delete from public.profissional_especialidade where profissional_id = p_id;
  insert into public.profissional_especialidade (profissional_id, especialidade_id)
  values (p_id, p_especialidade_id);

  delete from public.horario_atendimento
   where profissional_id = p_id and consultorio_id = p_consultorio_id;

  insert into public.horario_atendimento
    (profissional_id, consultorio_id, dia_semana, hora_inicio, hora_fim, duracao_min)
  select p_id, p_consultorio_id, h.dia_semana, h.hora_inicio, h.hora_fim,
         coalesce(h.duracao_min, 30)
  from jsonb_to_recordset(p_horarios)
       as h(dia_semana smallint, hora_inicio time, hora_fim time, duracao_min smallint);
end;
$function$;

create or replace function public.excluir_profissional(p_id bigint)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not public.eh_admin() then raise exception 'Sem permissão'; end if;

  if exists (select 1 from public.consulta where profissional_id = p_id) then
    raise exception 'Este profissional possui consultas registradas. Desative-o em vez de excluir.';
  end if;

  delete from public.horario_atendimento where profissional_id = p_id;
  delete from public.profissional_especialidade where profissional_id = p_id;
  delete from public.profissional_consultorio where profissional_id = p_id;
  delete from public.profissional where id = p_id;
end;
$function$;

create or replace function public.excluir_consultorio(p_id bigint)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not public.eh_admin() then raise exception 'Sem permissão'; end if;

  if exists (select 1 from public.consulta where consultorio_id = p_id) then
    raise exception 'Esta unidade possui consultas registradas. Desative-a em vez de excluir.';
  end if;
  if exists (select 1 from public.profissional_consultorio where consultorio_id = p_id) then
    raise exception 'Há profissionais vinculados a esta unidade. Exclua ou desative-os primeiro.';
  end if;

  delete from public.consultorio where id = p_id;
end;
$function$;

-- ---------------------------------------------------------------------
-- TRIGGER DE CADASTRO (cria perfil + cliente)
-- ---------------------------------------------------------------------
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------
-- RLS E POLICIES
-- ---------------------------------------------------------------------
alter table public.especialidade              enable row level security;
alter table public.consultorio                enable row level security;
alter table public.profissional               enable row level security;
alter table public.profissional_especialidade enable row level security;
alter table public.profissional_consultorio   enable row level security;
alter table public.horario_atendimento        enable row level security;
alter table public.cliente                    enable row level security;
alter table public.consulta                   enable row level security;
alter table public.perfil                     enable row level security;

-- admin escreve no catálogo
create policy "admin escreve" on public.especialidade              for all to authenticated using (public.eh_admin()) with check (public.eh_admin());
create policy "admin escreve" on public.consultorio                for all to authenticated using (public.eh_admin()) with check (public.eh_admin());
create policy "admin escreve" on public.profissional               for all to authenticated using (public.eh_admin()) with check (public.eh_admin());
create policy "admin escreve" on public.profissional_especialidade for all to authenticated using (public.eh_admin()) with check (public.eh_admin());
create policy "admin escreve" on public.profissional_consultorio   for all to authenticated using (public.eh_admin()) with check (public.eh_admin());
create policy "admin escreve" on public.horario_atendimento        for all to authenticated using (public.eh_admin()) with check (public.eh_admin());

-- leitura do catálogo para qualquer usuário logado
create policy "leitura especialidade"      on public.especialidade              for select to authenticated using (true);
create policy "leitura consultorio"        on public.consultorio                for select to authenticated using (ativo);
create policy "leitura profissional"       on public.profissional               for select to authenticated using (ativo);
create policy "leitura prof_especialidade" on public.profissional_especialidade for select to authenticated using (true);
create policy "leitura prof_consultorio"   on public.profissional_consultorio   for select to authenticated using (true);
create policy "leitura horario"            on public.horario_atendimento        for select to authenticated using (true);

-- perfil: cada um vê o próprio (sem policy de escrita: ninguém vira admin pelo app)
create policy "usuario ve o proprio perfil" on public.perfil
  for select to authenticated using (user_id = (select auth.uid()));

-- cliente
create policy "cliente ve o proprio ou admin" on public.cliente
  for select to authenticated
  using (user_id = (select auth.uid()) or public.eh_admin());

create policy "cliente edita o proprio" on public.cliente
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- consulta (o cliente agenda e cancela só pelas funções)
create policy "ver consultas" on public.consulta
  for select to authenticated
  using (
    public.eh_admin()
    or cliente_id in (select id from public.cliente where user_id = (select auth.uid()))
  );

create policy "admin atualiza consultas" on public.consulta
  for update to authenticated
  using (public.eh_admin()) with check (public.eh_admin());

-- fotos (Storage)
create policy "fotos leitura" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'fotos' and (
      (storage.foldername(name))[1] in ('profissionais', 'consultorios')
      or ((storage.foldername(name))[1] = 'clientes'
          and (storage.foldername(name))[2] = (select auth.uid())::text)
      or public.eh_admin()
    )
  );

create policy "fotos insercao" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'fotos' and (
      public.eh_admin()
      or ((storage.foldername(name))[1] = 'clientes'
          and (storage.foldername(name))[2] = (select auth.uid())::text)
    )
  );

create policy "fotos atualizacao" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'fotos' and (
      public.eh_admin()
      or ((storage.foldername(name))[1] = 'clientes'
          and (storage.foldername(name))[2] = (select auth.uid())::text)
    )
  )
  with check (
    bucket_id = 'fotos' and (
      public.eh_admin()
      or ((storage.foldername(name))[1] = 'clientes'
          and (storage.foldername(name))[2] = (select auth.uid())::text)
    )
  );

create policy "fotos exclusao" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'fotos' and (
      public.eh_admin()
      or ((storage.foldername(name))[1] = 'clientes'
          and (storage.foldername(name))[2] = (select auth.uid())::text)
    )
  );

-- ---------------------------------------------------------------------
-- PERMISSÕES (mínimas; a RLS decide quem pode o quê)
-- ---------------------------------------------------------------------
revoke all on all tables in schema public from anon, authenticated;

grant usage on schema public to authenticated;

grant select on public.perfil, public.cliente, public.consulta,
                public.especialidade, public.consultorio, public.profissional,
                public.profissional_especialidade, public.profissional_consultorio,
                public.horario_atendimento
  to authenticated;

grant insert, update, delete on public.especialidade, public.consultorio, public.profissional,
                                public.profissional_especialidade, public.profissional_consultorio,
                                public.horario_atendimento
  to authenticated;

-- o cliente só altera estas colunas do próprio cadastro
grant update (nome, data_nascimento, endereco) on public.cliente to authenticated;
-- só o admin passa pela policy de update em consulta
grant update on public.consulta to authenticated;

grant usage, select on all sequences in schema public to authenticated;

-- funções: bloqueia anônimos e libera só usuários logados
revoke execute on function public.horarios_disponiveis,
                           public.dias_atendimento,
                           public.agendar_consulta,
                           public.cancelar_consulta,
                           public.cadastrar_profissional,
                           public.atualizar_profissional,
                           public.excluir_profissional,
                           public.excluir_consultorio,
                           public.eh_admin,
                           public.handle_new_user
  from public, anon, authenticated;

grant execute on function public.horarios_disponiveis,
                          public.dias_atendimento,
                          public.agendar_consulta,
                          public.cancelar_consulta,
                          public.cadastrar_profissional,
                          public.atualizar_profissional,
                          public.excluir_profissional,
                          public.excluir_consultorio,
                          public.eh_admin
  to authenticated;
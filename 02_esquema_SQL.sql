-- =====================================================================
-- MedAgenda - bucket de fotos e dados iniciais
-- Rode DEPOIS do 01_schema.sql (as policies do bucket já estão lá).
-- =====================================================================

-- Bucket privado de fotos
insert into storage.buckets (id, name, public)
values ('fotos', 'fotos', false)
on conflict (id) do nothing;

-- Especialidades iniciais (os ícones são nomes que o app mapeia)
insert into public.especialidade (nome, icone) values
  ('Clínico Geral', 'stethoscope'),
  ('Cardiologia',   'heart-pulse'),
  ('Pediatria',     'baby'),
  ('Ortopedia',     'bone')
on conflict (nome) do nothing;
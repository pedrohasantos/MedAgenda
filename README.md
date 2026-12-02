# MedAgenda

Aplicativo mobile para agendamento de consultas em clínicas e consultórios, com duas áreas:

- **Cliente:** escolhe unidade, profissional, dia e horário; acompanha e cancela consultas; edita o perfil; adiciona a consulta ao calendário do celular ou ao Google Calendar.
- **Administrador:** acompanha, confirma e cancela consultas; cadastra, edita, desativa e exclui unidades e profissionais (com fotos e horários de atendimento).

**Tecnologias:** React Native (Expo + Expo Router), TypeScript e Supabase (Auth, PostgreSQL, Storage e RLS).

---

## 1. Pré-requisitos

| Item | Versão / observação |
|---|---|
| Node.js | 20 LTS ou superior |
| npm | vem com o Node |
| Git | para clonar o repositório |
| Conta no [Supabase](https://supabase.com) | o plano gratuito é suficiente |
| App **Expo Go** | no celular (Android ou iOS), ou um emulador configurado |

---

## 2. Instalação

```bash
git clone https://github.com/pedrohasantos/MedAgenda
cd MedAgenda
npm install
```

Se o `npm install` não trouxer algum pacote do Expo, instale pelo `expo install`, que escolhe a versão compatível com o seu SDK:

```bash
npx expo install @supabase/supabase-js @react-native-async-storage/async-storage react-native-url-polyfill \
  @expo/vector-icons expo-image-picker expo-file-system expo-calendar
```

### Dependências principais

| Pacote | Para que serve |
|---|---|
| `expo`, `expo-router` | base do app e navegação por arquivos (`src/app`) |
| `@supabase/supabase-js` | cliente do Supabase (auth, banco, storage) |
| `@react-native-async-storage/async-storage` | guarda a sessão do usuário no aparelho |
| `react-native-url-polyfill` | suporte a `URL`, exigido pelo Supabase no React Native |
| `@expo/vector-icons` | ícones das abas |
| `expo-image-picker` | escolher fotos da galeria |
| `expo-file-system` | ler a foto escolhida antes do upload |
| `expo-calendar` | gravar a consulta no calendário do aparelho |

O plugin do calendário já deve estar no `app.json`:

```json
["expo-calendar", { "calendarPermission": "O MedAgenda precisa acessar seu calendário para salvar suas consultas." }]
```

---

## 3. Configurar o Supabase

### 3.1 Criar o projeto

1. No painel do Supabase, crie um projeto novo.
2. Vá em **Project Settings → API** (ou botão **Connect**) e copie a **Project URL** e a **chave pública** (`anon` ou `publishable`).

> Nunca use a `service_role` / secret key no aplicativo.

### 3.2 Criar as variáveis de ambiente

Crie um arquivo `.env` **na raiz do projeto** (fora de `src`), sem aspas e sem espaços ao redor do `=`:

```dotenv
EXPO_PUBLIC_SUPABASE_URL=https://xxxxxxxx.supabase.co
EXPO_PUBLIC_SUPABASE_ANON_KEY=sua-chave-publica
```

Confirme que o `.env` está no `.gitignore`.

### 3.3 Criar o banco de dados

Os scripts do banco estão na pasta `supabase/` do repositório. No **SQL Editor** do Supabase, abra uma nova consulta, cole o conteúdo de cada arquivo e clique em **Run**, **nesta ordem**:

| Ordem | Arquivo | O que faz |
|---|---|---|
| 1 | `supabase/01_schema.sql` | Cria tipos, tabelas, restrição contra consultas sobrepostas, índices, funções (RPC), trigger de cadastro, RLS com policies (inclusive as do bucket de fotos) e permissões |
| 2 | `supabase/02_extras.sql` | Cria o bucket privado `fotos` e as especialidades iniciais |

Use um projeto **vazio**. Se o `01_schema.sql` falhar no meio, o mais simples é criar um projeto novo e rodar de novo, porque rodar duas vezes gera erros de "already exists".

Para conferir se deu certo, use as consultas da [seção 10.2](#102-conferir-se-o-banco-foi-criado-corretamente).

### 3.4 Permissões de tabela

As permissões já fazem parte do `01_schema.sql`: o papel `authenticated` recebe só o necessário e o papel `anon` não recebe nada. A RLS decide quem vê e altera cada linha.

Se aparecer `permission denied for table ...` ou `permission denied for function ...`, o script provavelmente não rodou até o fim. Rode a consulta abaixo e compare com o arquivo:

```sql
select table_name, string_agg(privilege_type, ', ') as permissoes
from information_schema.role_table_grants
where grantee = 'authenticated' and table_schema = 'public'
group by table_name
order by table_name;
```

Deve aparecer `SELECT` em todas as tabelas e `INSERT, UPDATE, DELETE` nas tabelas de catálogo. Em `cliente`, o `UPDATE` deve ser **por coluna** (`nome`, `data_nascimento` e `endereco`), e por isso não aparece nessa lista.

### 3.5 Autenticação por e-mail

Em **Authentication → Providers → Email**:

- **Desenvolvimento:** desative **Confirm email**. O servidor de e-mail padrão do Supabase tem limite baixo de envios por hora e causa o erro `email rate limit exceeded`.
- **Produção:** ative a confirmação e configure um SMTP próprio (Resend, Brevo, SendGrid etc.).

---

## 4. Executar o projeto

```bash
npx expo start -c
```

O `-c` limpa o cache. Use-o sempre que alterar o `.env`.

| Situação | Comando |
|---|---|
| Celular e computador na **mesma rede Wi-Fi** | `npx expo start -c` e escanear o QR code com o Expo Go |
| Redes diferentes, Codespaces ou outra máquina remota | `npx expo start --tunnel -c` (aceite instalar o `@expo/ngrok` se pedir) |
| Emulador Android | `npx expo start` e pressionar `a` |
| Simulador iOS (somente macOS) | `npx expo start` e pressionar `i` |

Abra o Expo Go, escaneie o QR code e aguarde o bundle carregar.

---

## 5. Primeiro uso

### 5.1 Criar o primeiro administrador

O papel de administrador **não pode ser concedido pelo aplicativo**, só pelo banco:

1. Abra o app e cadastre uma conta normalmente.
2. No SQL Editor, rode (trocando pelo seu e-mail):

   ```sql
   update public.perfil set papel = 'admin'
   where user_id = (select id from auth.users where email = 'SEU-EMAIL-AQUI');
   ```
3. Saia do app e entre de novo. Você verá as abas do administrador.

Para listar os administradores:

```sql
select u.email, p.papel
from public.perfil p
join auth.users u on u.id = p.user_id
where p.papel = 'admin';
```

### 5.2 Popular o sistema

Como administrador, nesta ordem:

1. **Unidades:** cadastre ao menos uma unidade.
2. **Profissionais:** cadastre um profissional, escolhendo especialidade, unidade, dias da semana e horário de atendimento.

### 5.3 Testar como cliente

Cadastre (ou entre com) outra conta, vá em **Agendar** e siga: unidade → profissional → dia → horário → confirmar. A consulta aparece em **Início**, e o administrador pode confirmá-la ou cancelá-la no painel dele.

---

## 6. Estrutura do projeto

```
MedAgenda/
├── .env                      # variáveis do Supabase (não versionar)
├── app.json
├── tsconfig.json
├── supabase/
│   ├── 01_schema.sql         # tipos, tabelas, funções, RLS e permissões
│   └── 02_extras.sql         # bucket de fotos e especialidades iniciais
└── src/
    ├── app/
    │   ├── _layout.tsx       # raiz: sessão e redirecionamento por papel
    │   ├── (auth)/           # login e cadastro
    │   ├── (cliente)/        # início, agendar, perfil
    │   └── (admin)/          # início, unidades, profissionais, perfil
    ├── components/           # Chip, Selo, FotoPicker, FotoSegura, BotaoAcao, BotaoCalendario, PerfilConta
    ├── contexts/             # AuthContext (sessão e papel do usuário)
    ├── lib/                  # supabase.ts (cliente) e formatacao.ts
    └── services/             # catalogo, consultas, admin, perfil, storage, calendario
```

---

## 7. Segurança

- Toda a regra de acesso está no **banco** (RLS, permissões por coluna e funções protegidas por `eh_admin()`). Esconder telas no app não protege nada por si só.
- O cliente **não** insere nem atualiza consultas diretamente: agenda e cancela pelas funções `agendar_consulta` e `cancelar_consulta`.
- Não coloque a `service_role` no app nem em variáveis `EXPO_PUBLIC_*`.
- Não deixe e-mails e senhas escritos em comentários ou arquivos do repositório.
- Os dados são sensíveis (saúde). Antes de publicar, avalie a LGPD: termo de consentimento, política de privacidade e exclusão de conta.

---

## 8. Solução de problemas

| Sintoma | Causa provável e solução |
|---|---|
| `Unable to resolve "@expo/vector-icons"` | `npx expo install @expo/vector-icons` |
| `supabaseUrl is required` ou `Variáveis ... não encontradas` | `.env` ausente, com espaços ao redor do `=` ou sem o prefixo `EXPO_PUBLIC_`. Reinicie com `-c` |
| `JSON Parse error: Unexpected character: <` | URL do Supabase errada (use só `https://xxxx.supabase.co`), projeto pausado (botão **Restore**) ou túnel caído |
| `window is not defined` | Execução no modo web/SSR. Teste no celular ou use `"web": { "output": "single" }` no `app.json` |
| `permission denied for table ...` | O `01_schema.sql` não rodou até o fim. Confira a seção 3.4 |
| `permission denied for function ...` | `grant execute on function public.<nome> to authenticated;` |
| `email rate limit exceeded` | Desative a confirmação de e-mail em desenvolvimento ou configure um SMTP |
| Usuário sempre entra como cliente | O `update` do papel não afetou nenhuma linha (e-mail errado) ou falta `grant select on public.perfil` |
| Cadastro: `Database error saving new user` | O trigger falhou ao inserir em `cliente` (coluna obrigatória ou CPF duplicado) |
| Foto não aparece | Arquivo enviado vazio (confira `metadata->>'size'` em `storage.objects`) ou policies do bucket `fotos` ausentes |
| App não abre no celular | Computador e celular em redes diferentes. Use `--tunnel` |
| Tela de início com spinner infinito | Confira se o `useFocusEffect` que chama `carregar()` está no arquivo |
| Aviso do `tsconfig.json` sobre `expo-module-scripts` | Use `"extends": "expo/tsconfig.base"` |

---

## 9. Scripts úteis

```bash
npx expo start -c            # inicia limpando o cache
npx expo start --tunnel -c   # inicia com túnel
npx expo install --check     # confere versões compatíveis com o SDK
npx tsc --noEmit             # checagem de tipos
```

---

## 10. Rodar o projeto com outro banco Supabase

Use esta seção quando outra pessoa (por exemplo, o cliente) precisar rodar o MedAgenda no **próprio** Supabase. O app não depende do projeto original: basta recriar o banco com os scripts da pasta `supabase/` e apontar o `.env` para as chaves novas.

### 10.1 Passo a passo para o cliente

1. **Clonar e instalar** o projeto (seção 2).
2. **Criar um projeto** em [supabase.com](https://supabase.com) e anotar a **Project URL** e a **chave pública** (*Project Settings → API*).
3. **Importar o banco.** No **SQL Editor**, execute **nesta ordem**:
   1. `supabase/01_schema.sql`
   2. `supabase/02_extras.sql`

   Se o editor reclamar do tamanho ou der timeout, rode pelo `psql` com a *connection string* do projeto (*Connect → Direct connection*):

   ```bash
   psql "postgresql://postgres:SENHA@db.REF_DO_CLIENTE.supabase.co:5432/postgres" -f supabase/01_schema.sql
   psql "postgresql://postgres:SENHA@db.REF_DO_CLIENTE.supabase.co:5432/postgres" -f supabase/02_extras.sql
   ```
4. **Configurar o `.env`** com as chaves **do cliente** (nunca as do projeto original):

   ```dotenv
   EXPO_PUBLIC_SUPABASE_URL=https://REF_DO_CLIENTE.supabase.co
   EXPO_PUBLIC_SUPABASE_ANON_KEY=chave-publica-do-cliente
   ```
5. **Autenticação.** Em *Authentication → Providers → Email*, desative **Confirm email** para testar. Em produção, ative e configure um SMTP próprio (seção 3.5).
6. **Rodar o app:** `npx expo start -c` (ou `--tunnel -c`, como na seção 4).
7. **Criar o primeiro administrador** (seção 5.1), saindo e entrando de novo no app.
8. **Cadastrar unidades e profissionais** pela área do administrador (seção 5.2).

### 10.2 Conferir se o banco foi criado corretamente

Rode no SQL Editor do projeto novo:

```sql
-- tabelas esperadas (devem aparecer 9)
select table_name from information_schema.tables
where table_schema = 'public'
  and table_name in ('cliente','consultorio','especialidade','profissional',
                     'profissional_especialidade','profissional_consultorio',
                     'horario_atendimento','consulta','perfil');

-- RLS ligada em todas
select tablename, rowsecurity from pg_tables where schemaname = 'public';

-- funções (RPC)
select routine_name from information_schema.routines
where routine_schema = 'public'
  and routine_name in ('eh_admin','handle_new_user','agendar_consulta','cancelar_consulta',
                       'horarios_disponiveis','dias_atendimento','cadastrar_profissional',
                       'atualizar_profissional','excluir_profissional','excluir_consultorio');

-- trigger de cadastro e bucket
select tgname from pg_trigger where tgname = 'on_auth_user_created';
select id, public from storage.buckets where id = 'fotos';
```

Devem aparecer 9 tabelas, `rowsecurity = true` em todas, as 10 funções, o trigger e o bucket `fotos` com `public = false`.

### 10.3 Problemas comuns na importação

| Sintoma | Causa provável e solução |
|---|---|
| `extension "btree_gist" does not exist` | Rode `create extension if not exists btree_gist;` e execute o `01_schema.sql` de novo em um projeto vazio |
| `type "papel_usuario" already exists` ou `relation ... already exists` | O script já foi executado parcialmente. Use um projeto novo e vazio, ou apague os objetos criados antes |
| `function public.eh_admin() does not exist` | Há uma policy ou função que usa `eh_admin()` antes de ela existir. Use o `01_schema.sql` completo, na ordem original, em um projeto vazio |
| Cadastro funciona, mas o usuário não ganha `perfil` | O `01_schema.sql` não foi executado até o fim (o trigger `on_auth_user_created` está no final da seção de funções) |
| `permission denied for table ...` | O `01_schema.sql` não rodou até o fim. Confira a seção 3.4 |
| Upload de foto falha | Falta o bucket `fotos` (rode o `02_extras.sql`) ou as policies do bucket (estão no `01_schema.sql`) |
| App continua usando o banco antigo | O `.env` não foi atualizado ou o app não foi reiniciado. Rode `npx expo start -c` |

### 10.4 Para quem mantém o projeto: atualizar os scripts

Sempre que o banco mudar (nova tabela, função ou policy), atualize o `01_schema.sql` e teste-o em um projeto vazio antes de entregar. A forma mais segura é **editar o arquivo à mão**, acrescentando a mudança no ponto certo da ordem: tipos → tabelas → restrições → índices → funções → trigger → RLS e policies → permissões.

Se preferir gerar o SQL a partir do projeto (*Schema Visualizer → Copy as SQL* ou `npx supabase db dump`, que exige Docker), **revise o resultado**, porque ele não está pronto para executar. Pontos que já deram problema:

- colunas de tipo enumerado aparecem como `USER-DEFINED` e precisam do nome do tipo (`public.status_consulta`, `public.papel_usuario`);
- colunas `character` aparecem sem tamanho e viram `char(1)`; use `character(2)` para siglas de UF;
- chaves estrangeiras compostas aparecem duplicadas, cada uma com uma coluna só; devem ser **uma** chave com as duas colunas;
- `on delete cascade` e verificações (`check`) podem ser perdidos;
- o trigger em `auth.users` e as policies em `storage.objects` ficam fora do schema `public` e precisam ser acrescentados;
- as permissões exportadas costumam trazer `TRUNCATE`, `TRIGGER` e `REFERENCES` para `authenticated`; mantenha só as mínimas do script atual.

**Cuidados:**

- Os scripts guardam só **estrutura**. Não exporte dados de clientes e consultas (LGPD).
- Não deixe senhas, chaves nem *connection strings* escritas nos arquivos.
- Os dados iniciais (especialidades) ficam no `02_extras.sql`.


#Duvidas

qualquer duvida aqui esta meu email para contato:
pedro.00000849096@unicap.br ou afonsovich@gmail.com

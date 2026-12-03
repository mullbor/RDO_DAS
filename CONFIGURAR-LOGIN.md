# Como ligar o login com Microsoft

Sem configuração, o app funciona como antes: tudo fica só no celular.
Depois destes passos, cada pessoa entra com a conta Microsoft da empresa (a mesma do Outlook e do Teams). Os sites, RDOs e fotos passam a ficar num servidor compartilhado.

São 3 partes: **Supabase** (servidor, que você cria), **Microsoft Entra ID** (feito pela TI da empresa) e **publicação do app**.

---

## 1. Criar o servidor no Supabase (você)

1. Crie uma conta em https://supabase.com e um projeto novo.
   - Região: **South America (São Paulo)**.
   - Guarde a senha do banco num lugar seguro.
2. No painel do projeto, abra **SQL Editor**. Cole todo o conteúdo de `supabase/schema.sql` e clique em **Run**.
3. Ainda no SQL Editor, defina o domínio de e-mail da empresa. Contas de outros domínios ficam bloqueadas no servidor:
   ```sql
   insert into public.ajustes values ('dominio', 'suaempresa.com.br')
     on conflict (chave) do update set valor = excluded.valor;
   ```
4. Em **Project Settings → API**, anote:
   - **Project URL** (ex.: `https://abcd1234.supabase.co`)
   - **anon public key**

## 2. Registrar o app na Microsoft (TI da empresa)

Peça à TI para fazer o registro abaixo. Em quase toda empresa, só um administrador pode fazer isso ou aprovar.

1. No portal do **Microsoft Entra ID**, abra **App registrations → New registration**.
   - Nome: `RDO Implantação DAS`
   - Tipos de conta: **Accounts in this organizational directory only (single tenant)**. Isso garante que só gente da empresa entra.
   - Redirect URI (Web): `https://SEU-PROJETO.supabase.co/auth/v1/callback`
2. Em **Certificates & secrets**, crie um **client secret** e anote o valor. A TI deve definir a validade e avisar antes de vencer.
3. Em **Token configuration**, adicione o optional claim **email** ao token de ID.
4. Em **API permissions**, deixe `openid`, `email`, `profile` e `User.Read` (Microsoft Graph, delegated). Se a empresa exigir, a TI clica em **Grant admin consent**.
5. A TI repassa para você: **Application (client) ID**, **Directory (tenant) ID** e o **client secret**.

## 3. Ligar a Microsoft no Supabase (você)

1. Em **Authentication → Sign In / Providers → Azure**, ative e preencha:
   - Client ID e Secret: os valores do passo 2.
   - Azure Tenant URL: `https://login.microsoftonline.com/DIRECTORY-TENANT-ID`
2. Em **Authentication → URL Configuration**:
   - Site URL: o endereço onde o app será publicado (ex.: `https://rdo-das.netlify.app`)
   - Redirect URLs: adicione o mesmo endereço.

## 4. Configurar e publicar o app

1. Preencha `config.js`:
   ```js
   window.RDO_CONFIG = {
     supabaseUrl: 'https://abcd1234.supabase.co',
     supabaseAnonKey: 'cole-a-anon-key-aqui',
     dominio: 'suaempresa.com.br'
   };
   ```
   A anon key pode ficar no app. Ela é pública por definição, e quem protege os dados são as regras do banco. **Nunca** coloque aqui a `service_role key` nem o client secret da Microsoft.
2. Publique a pasta inteira (`index.html`, `config.js`, `vendor/`) em qualquer hospedagem com HTTPS: Netlify, Vercel, GitHub Pages ou o servidor web da empresa.

## 5. Primeiro acesso

- **A primeira pessoa que entrar vira dona e gestora do app.** Entre você primeiro.
- As outras pessoas entram como **executor**. Em **Equipe**, você muda o papel, define apelidos e marca **Sem acesso** para quem sair da equipe.
- Em **Editar site**, escolha os executores de cada site. Executor só vê os sites atribuídos a ele.
- Se você já tem dados no celular, toque em **Enviar dados antigos deste celular** depois de entrar.

## Regras de acesso (aplicadas no servidor)

| Ação | Gestor | Executor |
|---|---|---|
| Ver sites e RDOs | todos | só dos sites atribuídos |
| Criar/editar/apagar sites | sim | não |
| Criar RDO | sim | nos sites atribuídos |
| Editar/apagar RDO | todos | só os seus, enquanto não finalizados |
| Mudar papéis / desativar pessoas | sim | não |
| Ver histórico de alterações (tabela `historico`) | sim | não |

O dono do app é sempre gestor e não pode ser desativado.

## Sem internet na obra

O app guarda uma cópia no celular. Se o sinal cair com o app aberto, a pessoa continua vendo os dados e salvando RDOs. As alterações ficam na fila ("aguardando envio") e sobem sozinhas quando a internet voltar. O primeiro login de cada pessoa precisa de internet.

Limitação atual: o app ainda não abre do zero sem internet. Para isso falta transformá-lo em PWA (service worker), que é o próximo passo recomendado.

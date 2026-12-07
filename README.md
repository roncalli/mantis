# MantisBT 2.29.0 em Docker (local + VPS)

- **MantisBT 2.29.0**: versão estável mais recente, lançada em 22/11/2026
- **PHP 8.4 + Apache** (`php:8.4-apache`)
- **MariaDB 11.4 LTS**
- **Caddy 2**, só na VPS, com HTTPS automático via Let's Encrypt
- **Mailpit**, só para testes locais: captura os e-mails enviados

```
.
├── Dockerfile                 # imagem do Mantis (baixa o zip oficial e confere o SHA-256)
├── docker-entrypoint.sh       # gera o config_inc.php a partir do .env
├── php.ini
├── docker-compose.yml         # base (db + mantis)
├── docker-compose.dev.yml     # + Mailpit (local)
├── docker-compose.prod.yml    # + Caddy/HTTPS (VPS)
├── caddy/Caddyfile
├── config/config_local.php    # suas customizações do Mantis
├── scripts/backup.sh
├── scripts/restore.sh
└── .env.example
```

---

## 1. Testar localmente

```bash
cp .env.example .env
```

Edite o `.env` e troque **MANTIS_DB_PASSWORD**, **DB_ROOT_PASSWORD** e **MANTIS_CRYPTO_SALT**. Para gerar valores:

```bash
openssl rand -base64 48
```

Suba os containers:

```bash
docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --build
```

1. Abra **http://localhost:8080/admin/install.php**.
2. Os dados do banco já vêm preenchidos. Clique em **Install/Upgrade Database**.
3. Entre em **http://localhost:8080** com usuário `administrator` e senha `root`. **Troque a senha na hora.**
4. Os e-mails enviados pelo Mantis aparecem em **http://localhost:8025**.

Comandos úteis:

```bash
docker compose logs -f mantis
```

```bash
docker compose down
```

`docker compose down -v` também apaga o banco e os anexos.

---

## 2. Publicar na VPS

Pré-requisitos:

- Docker e o plugin compose instalados na VPS
- Um registro DNS **A** apontando o domínio para o IP da VPS
- Portas **80** e **443** liberadas no firewall

```bash
# copie a pasta para a VPS (ex.: /opt/mantis-docker)
scp -r mantis-docker usuario@sua-vps:/opt/
```

```bash
ssh usuario@sua-vps
cd /opt/mantis-docker
cp .env.example .env && nano .env
```

No `.env` da VPS:

- `DOMAIN=mantis.seudominio.com.br`
- Senhas e salt **novos**, diferentes dos usados localmente
- SMTP real em `MANTIS_SMTP_HOST`, `MANTIS_SMTP_PORT`, `MANTIS_SMTP_USER` e `MANTIS_SMTP_PASSWORD` (Gmail, SES, Brevo etc.)
- `MANTIS_ENABLE_ADMIN=true` só na primeira instalação

Suba os containers:

```bash
docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --build
```

1. Acesse `https://SEU_DOMINIO/admin/install.php` e instale o banco.
2. Entre com `administrator` / `root` e **troque a senha**.
3. No `.env`, mude para `MANTIS_ENABLE_ADMIN=false` e aplique:

```bash
docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d
```

Com isso, a pasta `/admin` sai do site: o endereço responde 404 e o aviso "Diretório Admin deve ser removido" some da tela de login.

### VPS que já tem outro proxy nas portas 80/443

Se outro projeto da VPS já roda um Caddy/Nginx nas portas 80/443, use `docker-compose.proxy.yml` no lugar do `docker-compose.prod.yml`. Assim o Mantis não sobe um Caddy próprio.

1. Descubra a rede Docker do proxy existente e coloque o nome em `PROXY_NETWORK` no `.env`:
   ```bash
   docker inspect NOME_DO_CONTAINER_DO_PROXY --format '{{json .NetworkSettings.Networks}}'
   ```
2. Suba o Mantis:
   ```bash
   docker compose -f docker-compose.yml -f docker-compose.proxy.yml up -d --build
   ```
3. Cole o conteúdo de `caddy/site-proxy-externo.caddy` no Caddyfile do proxy existente e recarregue-o (`caddy reload`). O proxy encontra o Mantis pelo nome `mantis-app`.

### Levar os dados que você criou no teste local

No ambiente local:

```bash
./scripts/backup.sh
```

```bash
scp backups/* usuario@sua-vps:/opt/mantis-docker/backups/
```

Na VPS, depois de subir os containers:

```bash
./scripts/restore.sh backups/mantis-db-AAAAMMDD-HHMMSS.sql.gz backups/mantis-uploads-AAAAMMDD-HHMMSS.tar.gz
```

Se fizer isso, não precisa rodar o `install.php` na VPS. O `MANTIS_CRYPTO_SALT` pode ser diferente; a única consequência é que os usuários precisam logar de novo.

### Backup automático (cron da VPS)

Adicione no `crontab -e`:

```
0 3 * * * cd /opt/mantis-docker && ./scripts/backup.sh >> backups/backup.log 2>&1
```

O script guarda os 14 últimos backups. Copie a pasta `backups/` para fora da VPS de vez em quando.

---

### Desempenho e limites

O `.env` controla quanto da VPS o Mantis pode usar. Os valores padrão pensam numa VPS de 4 vCPU e 8 GB que também roda outros sistemas:

| Variável | Padrão | O que faz |
|---|---|---|
| `APACHE_MAX_WORKERS` | 60 | requisições atendidas ao mesmo tempo |
| `DB_BUFFER_POOL` | 512M | cache do MariaDB; suba para 1G quando a base passar de dezenas de milhares de casos |
| `MANTIS_CPUS` / `MANTIS_MEM` | 3 / 2g | limite do container do Mantis (só `prod.yml` e `proxy.yml`) |
| `DB_CPUS` / `DB_MEM` | 2 / 1g | limite do container do banco (só `prod.yml` e `proxy.yml`) |

Swap na VPS (evita que o Linux mate o banco num pico de memória):

```bash
sudo ./scripts/criar-swap.sh        # 2G; ou: sudo ./scripts/criar-swap.sh 4G
```

Teste de carga (só leitura, ~2,5 min com o Mantis no limite de CPU; rode fora do horário de uso):

```bash
./scripts/teste-carga.sh USUARIO
```

No fim, o script mostra quantas páginas por segundo o servidor aguenta e estima quantos usuários ativos ele suporta ao mesmo tempo.

## 3. Atualizar o MantisBT no futuro

1. Faça um backup com `./scripts/backup.sh`.
2. No `Dockerfile`, mude `MANTIS_VERSION` e `MANTIS_SHA256`. O hash aparece na página de download do SourceForge, ou calcule com `sha256sum` sobre o zip.
3. Coloque `MANTIS_ENABLE_ADMIN=true` no `.env`.
4. Recrie o container com `up -d --build`, usando os mesmos arquivos `-f` de antes.
5. Abra `/admin/install.php` e clique em **Upgrade**.
6. Volte para `MANTIS_ENABLE_ADMIN=false` e rode `up -d` de novo.

## Customizar o Mantis

O `config_inc.php` é **gerado a cada start** a partir do `.env`, então não edite esse arquivo. Coloque qualquer outra configuração em `config/config_local.php` e aplique com:

```bash
docker compose restart mantis
```

## Avisos esperados em `admin/check`

- *"core_path / config_path … outside the web root"*: é o layout padrão do pacote. O acesso direto a essas pastas já está bloqueado e responde 403.
- *"Release information for MySQL 11.4 series is not available"*: a checagem do Mantis não reconhece o versionamento do MariaDB. Pode ignorar.

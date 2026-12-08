# Demo pública do Lotou

Roda o ambiente completo numa VM, com HTTPS, para mostrar o projeto por uma URL. A decisão e as alternativas estão no [ADR 39](../docs/adr/0039-demo-publica-na-vm-com-caddy.md).

```
internet ──443──▶ Caddy ─┬─▶ <domínio>          loja + API + painel ao vivo (nginx da loja)
                         ├─▶ auth.<domínio>     login (Keycloak; só /realms e /resources)
                         └─▶ grafana.<domínio>  dashboards e traces (somente leitura)
```

Só o Caddy abre portas (80 e 443). Bancos, Kafka, RabbitMQ, Mailpit e o resto ficam na rede interna do Docker.

## O que a VM precisa ter

| Item | Mínimo |
| --- | --- |
| RAM | 8 GB, mais 4 GB de swap (veja abaixo) |
| Disco | 30 GB livres |
| Docker Compose | 2.24 ou mais novo (`docker compose version`) |
| Portas | 80 e 443 abertas para a internet |
| DNS | o domínio apontando para o IP da VM. No DuckDNS, `auth.<domínio>` e `grafana.<domínio>` já apontam para o mesmo IP, sem criar nada |
| Outros | `git`, `make`, `python3` e `openssl` |

Para não precisar de `sudo` em cada comando, coloque seu usuário no grupo do Docker e entre de novo na sessão:

```bash
sudo usermod -aG docker $USER
```

Um swap de 4 GB dá folga no primeiro build, quando o Maven e o Node compilam as imagens:

```bash
sudo fallocate -l 4G /swapfile && sudo chmod 600 /swapfile && sudo mkswap /swapfile && sudo swapon /swapfile
```

## Subir

1. Clone o repositório e entre na pasta.

2. Gere o `.env` e o realm do Keycloak, com o seu domínio:

   ```bash
   make demo-config DOMINIO=lotou.duckdns.org
   ```

   O `.env` recebe senhas e chaves novas e fica legível só por você. **Se ele já existir, não é alterado.** Guarde uma cópia: ele guarda as senhas dos bancos.

3. Suba (o primeiro build leva vários minutos):

   ```bash
   COMPOSE_PARALLEL_LIMIT=2 make demo-up
   ```

4. Carregue os shows e as vendas fictícias:

   ```bash
   make demo-seed
   ```

5. Abra `https://<domínio>`.

## Contas de demonstração

| Usuário | Senha | Papel |
| --- | --- | --- |
| `comprador` | `lotou123` | compra ingressos |
| `produtor` | `lotou123` | painel do produtor |
| `portaria` | `lotou123` | leitor da portaria |

O cadastro de novos compradores também está aberto. O console de administração do Keycloak não é exposto; a senha do administrador está no `.env` (`KEYCLOAK_ADMIN_PASSWORD`) e o acesso é feito pela VM.

O Grafana abre sem login. Para editar, entre em `https://grafana.<domínio>/login` como `admin`, com `GRAFANA_ADMIN_PASSWORD` do `.env`.

## Rotinas

O seed cria a cada dia um show de hoje, com os portões abertos. Agende com `crontab -e`:

```cron
0 8 * * * cd $HOME/lotou && make demo-seed >> $HOME/lotou-seed.log 2>&1
```

| Para | Comando |
| --- | --- |
| Atualizar para uma versão nova | `git pull && COMPOSE_PARALLEL_LIMIT=2 make demo-up` |
| Ver o que está rodando e quanto usa | `docker compose -f compose.yaml -f deploy/compose.demo.yaml ps` e `docker stats --no-stream` |
| Ver o log de um serviço | `docker compose -f compose.yaml -f deploy/compose.demo.yaml logs -f caddy` |
| Derrubar, mantendo os dados | `make demo-down` |
| Recomeçar do zero (apaga os dados, mantém os certificados) | `make demo-reset` |

Para trocar de domínio, apague o `.env` e rode `make demo-reset` depois de `make demo-config`: os bancos foram criados com as senhas do `.env` antigo.

## O que está exposto e o que não está

- **Aberto:** a loja e a API (atrás do rate limit do gateway), o login, o Grafana (leitura) e as rotas `/realms` e `/resources` do Keycloak.
- **Fechado:** todas as portas de bancos, brokers, Mailpit, Kafka UI e Collector; o console de administração do Keycloak.
- **Segredos:** todos novos e aleatórios, no `.env` (que não vai para o Git). As contas de serviço do Keycloak têm segredos próprios.
- **Cuidados:** o Grafana anônimo consulta os bancos com um usuário de leitura (`observer`); o CPF só existe como hash e os dados são fictícios, mas não cadastre dado real. O Keycloak roda em modo `start-dev`, o mesmo do ambiente local.

## Problemas comuns

- **O certificado não sai.** O Caddy precisa alcançar as portas 80 e 443 da VM pela internet, e os três nomes precisam resolver para o IP dela. Veja `docker compose -f compose.yaml -f deploy/compose.demo.yaml logs caddy`. Teste de fora da universidade: `curl -I http://<domínio>`.
- **O login volta com erro de redirecionamento.** O realm foi gerado para outro domínio. Rode `make demo-config DOMINIO=<domínio certo>` (o realm é refeito; o `.env` não) e `make demo-reset`.
- **`ports: !reset` não é aceito.** O Compose é mais antigo que o 2.24.
- **Falta memória no build.** Confira o swap e use `COMPOSE_PARALLEL_LIMIT=1`.

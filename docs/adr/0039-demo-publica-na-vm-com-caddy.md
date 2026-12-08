# 0039. Demo pública numa VM, com o Compose atrás de um Caddy e o login num subdomínio

- **Status:** aceita
- **Data:** 2026-12-08

## Contexto

O projeto precisa de uma URL para mostrar a recrutadores. O ambiente completo (20 containers, cerca de 4,3 GB em repouso) tem Kafka, RabbitMQ, dois Redis, Postgres, MongoDB, Keycloak e consumidores que ficam ligados o tempo todo. Nada disso roda em plataformas só de front-end e funções curtas, como a Vercel. A questão em aberto do documento era "só local, ou uma VPS barata para uma versão no ar?".

Há uma VM (8 GB de RAM) acessível pela internet e um domínio gratuito do DuckDNS. A internet pública traz três problemas que o ambiente local não tem: as senhas e os segredos de desenvolvimento, as portas dos bancos e brokers abertas, e o login, que hoje assume `localhost`.

## Decisão

- **Tudo na mesma VM**, com o mesmo Compose do ambiente local. Um arquivo à parte, `deploy/compose.demo.yaml`, soma-se a ele (`make demo-up`); o ambiente local não muda.
- **Só o Caddy publica portas (80 e 443).** Ele pede e renova sozinho os certificados do Let's Encrypt. Todas as outras portas publicadas (bancos, Kafka, RabbitMQ, Mailpit, Keycloak, Collector, Grafana) são removidas com `ports: !reset []`.
- **Três nomes, um IP.** `<domínio>` é a loja (o nginx da loja continua levando `/api` ao gateway, no mesmo domínio, sem CORS), `auth.<domínio>` é o Keycloak e `grafana.<domínio>` é o Grafana. O DuckDNS resolve qualquer subdomínio de um domínio seu para o mesmo IP, então não há mais nada a registrar.
- **Keycloak no subdomínio `auth.`**, e só `/realms/*` e `/resources/*` chegam a ele; o console de administração não é exposto. O emissor dos tokens e `KC_HOSTNAME` vêm de `KEYCLOAK_PUBLIC_URL`, com `http://localhost:8180` de padrão (o ambiente local não muda).
- **O Angular descobre o Keycloak pelo endereço em que está aberto.** Em `localhost`, usa o Keycloak local; em qualquer outro endereço, `auth.` + o host da loja. A mesma imagem serve em qualquer domínio, sem configuração no momento do build.
- **Segredos gerados, fora do Git.** `deploy/gerar-configuracao.py` cria o `.env` (senhas dos bancos, do RabbitMQ, do Keycloak e do Grafana, chaves de assinatura dos ingressos, segredos das contas de serviço) e o realm da demo (`deploy/lotou-realm.demo.json`, com o domínio e os segredos do `.env`). Se o `.env` já existe, não é tocado: os bancos foram criados com as senhas dele.
- **Grafana aberto para leitura.** Visitantes veem os dashboards e os traces sem login; só o administrador edita. É o que mostra a engenharia a quem avalia.
- **Dados da demo repostos por rotina.** `make demo-seed` (por cron, uma vez por dia) cria o show do dia e as vendas de demonstração; `make demo-reset` apaga os dados, menos os certificados, e recomeça.
- **As contas de demonstração do realm** (`comprador`, `produtor` e `portaria`) mantêm a senha publicada, para quem avalia entrar nos três papéis. O cadastro continua aberto.

## Alternativas consideradas

- **Front na Vercel e backend na VM.** Quebra a premissa de que a loja e a API ficam no mesmo domínio (CORS, redirecionamentos do login, SSE) e não economiza nada: o peso está no backend.
- **Demo estática na Vercel, com dados fixos.** Sempre no ar e grátis, mas é outro caminho de código e esconde o que o projeto tem de mais forte (saga, mensageria, traces). Fica como plano B, junto com o vídeo.
- **Túnel (Cloudflare Tunnel).** Resolveria uma VM sem portas abertas; não é necessário aqui e acrescentaria um serviço de terceiros.
- **Keycloak no mesmo domínio, sob `/auth`.** Exigiria `--http-relative-path` e mudaria o healthcheck e o emissor; o subdomínio não mexe em nada disso.
- **Domínio do build.** Uma `configuration` do Angular com o domínio gravado exigiria um build diferente por ambiente.

## Consequências

- Subir a demo é `make demo-config`, `make demo-up` e `make demo-seed`.
- O Keycloak continua em `start-dev`, o modo que o ambiente local já testa. Para produção de verdade, o passo seguinte é `start` com build otimizado, cache distribuído e um banco dedicado.
- O Grafana anônimo consulta os bancos com o usuário `observer` (somente leitura). Qualquer visitante, em princípio, consegue pedir uma consulta SQL arbitrária ao Grafana por essa conta. Os dados são fictícios e o CPF só existe como hash, mas é uma exposição consciente: não coloque dado real nessa demo.
- A demo mostra a página de login do Keycloak com contas de senha pública. Vale um aviso de "ambiente de demonstração, nenhum pagamento real" na loja (a fazer).
- Uma única VM é um único ponto de falha. Para uma demonstração, é aceitável.
- Com 8 GB, o ambiente usa cerca de 4,3 GB em repouso; o build das imagens (Maven e Node) e o `lgtm` depois de uma carga são os picos. Um swap de 4 GB e `COMPOSE_PARALLEL_LIMIT=2` no primeiro `demo-up` dão folga.

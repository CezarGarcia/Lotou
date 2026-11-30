# Lotou.

Plataforma de venda de ingressos para shows: loja, painel do produtor e portaria. O produto é completo, mas o que o projeto quer mostrar é a engenharia por trás da abertura de vendas, quando dezenas de milhares de pessoas disputam poucos milhares de ingressos no mesmo minuto e o sistema não pode vender além da capacidade, vender o mesmo assento duas vezes nem cair.

É um projeto de portfólio, construído em fases. O documento de produto e arquitetura está em [`docs/projeto.md`](docs/projeto.md); as decisões, em [`docs/adr/`](docs/adr/).

![Loja do Lotou: busca de shows](docs/img/loja-busca.png)

## Onde o projeto está

**Fases 0 a 4, 6 e 7 concluídas; a fase 8 está com a interface nova pronta e falta o vídeo.** O que já funciona:

- o ambiente inteiro sobe com um comando;
- o produtor cadastra e publica shows pela API, e a loja busca e exibe;
- **a compra funciona de ponta a ponta na loja:** login, escolha das cadeiras num mapa que se atualiza sozinho, reserva de 10 minutos, pagamento simulado e ingresso emitido;
- **a abertura de vendas aguenta disputa:** reserva atômica num script Lua no Redis, fila virtual com sorteio nos shows de alta demanda, rate limit no gateway e cache da página do show, tudo medido com k6;
- a autenticação é de verdade (Keycloak, OAuth 2.0 e JWT validado no gateway e em cada serviço);
- **o pagamento é uma saga pelo Kafka:** pedido, pagamento e confirmação da reserva trocam comandos e eventos com outbox, e um pagamento recusado ou uma reserva expirada são compensados sem deixar ingresso preso;
- **o comprador recebe o ingresso por e-mail:** um PDF com o QR code assinado de cada ingresso, gerado e enviado por workers no RabbitMQ, com retry, prioridade e DLQ;
- **o produtor acompanha a venda ao vivo:** um painel por WebSocket mostra vendas por setor, receita e um feed de atividade, e uma venda aparece nele menos de meio segundo depois do clique em pagar;
- **o ciclo do ingresso fecha:** taxa de serviço e cupons no pagamento, cancelamento com reembolso integral (o ingresso volta à venda e o uso do cupom também), show cancelado com reembolso em massa sob controle de vazão, e a portaria lendo o QR no celular e barrando a segunda entrada;
- o produtor vê as vendas, os cupons e o relatório financeiro de cada show (com PDF por e-mail) em read models que se reconstroem do zero, sem parar, a partir do Kafka;
- cada requisição gera um trace que atravessa os serviços, o Kafka, o banco e o Redis;
- **a interface tem cara de show:** cada show é um cartaz de lambe-lambe com a cor do artista, a loja e a portaria usam um tema escuro e o painel do produtor um tema claro, inclusive na tela de login ([ADR 36](docs/adr/0036-visual-de-cartaz-e-design-system-da-loja.md));
- **o ingresso abre sem internet:** a loja é um PWA, e os ingressos dos próximos shows ficam guardados no celular, com o QR, para a porta do show lotado, onde o sinal some ([ADR 37](docs/adr/0037-pwa-com-ingresso-offline.md));
- **a portaria também funciona sem internet:** o QR é assinado com Ed25519, o leitor confere no próprio celular contra a lista do show e envia as leituras quando a rede volta, com a entrada dupla registrada e alertada ([ADR 38](docs/adr/0038-portaria-offline-com-qr-ed25519.md)).

| Fase | Entrega | Estado |
| --- | --- | --- |
| 0. Fundação | Compose, CI, OpenTelemetry, gateway, shows e loja Angular | concluída |
| 1. Pedidos e estoque | inventory e order no Postgres, reserva com lock no banco | concluída |
| 2. Redis e abertura de vendas | cache, fila virtual, reserva em Lua e mapa de assentos | concluída |
| 3. Kafka e saga | outbox, saga com pagamento simulado e read models | concluída |
| 4. RabbitMQ e tempo real | ingresso com QR code, DLQ e painel ao vivo | concluída |
| 5. Agente de IA | assistente do produtor com LangGraph | por último, como complemento |
| 6. Produto completo | check-in, cancelamento, cupons e relatório financeiro | concluída |
| 7. Vitrine | testes de carga e caos, SLOs, alertas e testes ponta a ponta | concluída |
| 8. Interface e vídeo | revisão de UI e UX do sistema inteiro e o vídeo de apresentação | interface pronta; falta o vídeo |

A fase 1 reservou com lock no Postgres de propósito: ela é a linha de base que a reserva no Redis superou na fase 2. Os dois motores continuam no código, e o teste de carga compara um com o outro.

## Como rodar

Você precisa de Docker (com Compose) e `make`. O ambiente usa cerca de 5,5 GB de memória.

```bash
make up     # sobe tudo e espera ficar saudável (a primeira vez constrói as imagens)
make seed   # cria cinco locais e cinco shows fictícios
make smoke  # compra um ingresso de ponta a ponta e confere os traces
make e2e    # as mesmas compras pela loja, num navegador (Playwright)
```

| O quê | Onde |
| --- | --- |
| Loja | http://localhost:4200 |
| API (pelo gateway) | http://localhost:8080/api/v1/shows |
| Grafana (Tempo, Prometheus e Loki) | http://localhost:3000 |
| Keycloak | http://localhost:8180 (`admin` / `admin`) |
| Kafka UI (tópicos, mensagens e lag) | http://localhost:8090 |
| RabbitMQ (filas, retry e DLQ) | http://localhost:15672 (`lotou` / `lotou`) |
| Mailpit (os e-mails enviados) | http://localhost:8025 |

O realm do Keycloak já vem com três usuários de teste, um por papel: `comprador`, `produtor` e `portaria`, todos com a senha `lotou123`.

Outros comandos: `make test` roda os testes de todos os serviços, `make down` derruba o ambiente e `make clean` apaga também os dados. `make help` lista tudo.

Se você já tinha o ambiente de uma versão anterior, rode `make clean` antes do `make up`: o realm do Keycloak e os bancos do Postgres só são criados com o volume vazio.

## A compra na loja

Entre na loja com `comprador` / `lotou123`, abra um show em venda e escolha o setor. Nas cadeiras numeradas, o mapa mostra o que está livre e muda sozinho quando outra pessoa reserva (SSE). A reserva segura os ingressos por 10 minutos, e o pagamento é simulado.

![Página do show com o cartaz, os setores e o painel de compra](docs/img/loja-show.png)

![Checkout com o mapa de cadeiras](docs/img/loja-mapa-de-cadeiras.png)

No pagamento, o resumo vem da cotação do order-service: ingressos, desconto do cupom (só sobre os ingressos) e a taxa de serviço de 10%, quando o show a repassa ao comprador. Cada show do seed tem um cupom de lançamento (no "Baile da Maré Cheia", `MARE10`), e o produtor cria outros na aba **Cupons** do painel.

![Reserva com o cronômetro de 10 minutos, o cupom e a taxa de serviço](docs/img/loja-cupom-e-taxa.png)

Depois do pagamento, a página do pedido mostra o QR code de cada ingresso, e o mesmo QR chega por e-mail num PDF (veja no Mailpit). A loja é um PWA: os ingressos dos próximos shows ficam guardados no aparelho e abrem sem internet, em **Ingressos salvos**, que é justamente o que falta na porta de um show lotado ([ADR 37](docs/adr/0037-pwa-com-ingresso-offline.md)).

![Pedido confirmado com o QR code do ingresso](docs/img/pedido-qr.png)

No celular, a loja tem uma barra de abas embaixo, o botão de compra fica preso na tela, e os ingressos salvos abrem mesmo sem sinal:

![A loja no celular: a vitrine com o cartaz do show em destaque, a página do show com o botão de escolher setor preso embaixo, o ingresso como canhoto com o QR, e os ingressos salvos abrindo sem internet](docs/img/loja-celular.png)

Até 7 dias depois da compra, e com mais de 48 horas para o show, o comprador cancela o pedido inteiro e recebe tudo de volta, taxa incluída. O ingresso é cancelado na hora (a portaria passa a barrá-lo), o pagamento é estornado pela saga de reembolso, o ingresso volta à venda e chega o e-mail de reembolso.

![Pedido reembolsado](docs/img/pedido-reembolsado.png)

Num show de alta demanda (no seed, "Nação Coral"), a compra passa antes pela fila virtual: a sala de espera abre 30 minutos antes das vendas, as posições de quem estava na sala são sorteadas na abertura e o checkout admite um número fixo de pessoas por segundo.

## O painel do produtor

Entre com `produtor` / `lotou123` (os shows do seed são dele) e abra **Painel**. O painel de cada show recebe por WebSocket, do analytics-service, as vendas por setor e a receita a cada segundo e um feed de atividade (pedido confirmado ou cancelado, lote aberto ou esgotado). Uma compra na loja aparece no painel em menos de meio segundo, contando a saga inteira.

![Painel ao vivo do produtor](docs/img/painel-ao-vivo.png)

A aba **Financeiro** mostra o valor a receber (vendas brutas − descontos − reembolsos − taxa absorvida), com a conta aberta, os reembolsos que falharam para tentar de novo e um botão que manda o relatório em PDF por e-mail. A aba **Cupons** cria, pausa e acompanha os cupons do show. **Cancelar show** reembolsa todos os pedidos confirmados, 20 por segundo, para não sobrecarregar o pagamento.

![Relatório financeiro do produtor](docs/img/painel-financeiro.png)

## A portaria

Entre com `portaria` / `lotou123` no celular e abra **Portaria**: escolha o show e o portão, e o leitor usa a câmera traseira (ou um leitor USB, ou o código digitado). O seed cria todo dia um show de hoje, "Ensaio Aberto", com os portões já abertos. A primeira leitura de um ingresso fica verde; a segunda, em qualquer portão, fica amarela e diz quando e por onde ele entrou; QR forjado ou ingresso cancelado ficam vermelhos.

![Portaria no celular: o portão A configurado para atender só a pista; sem internet, a entrada liberada no próprio celular com o selo "validado neste aparelho"; o leitor avisando que a leitura espera a rede; e, num segundo celular do mesmo portão, a entrada dupla detectada quando os dois voltam a ter internet](docs/img/portaria.png)

O checkin-service tem a própria cópia dos ingressos, alimentada pelo Kafka, e continua funcionando com o order-service fora do ar ([ADR 14](docs/adr/0014-portaria-com-copia-local-dos-ingressos.md)).

E a portaria funciona sem internet, como nas telas acima: ao abrir o show, o leitor baixa a lista dos ingressos e a chave pública que confere o QR. Se o servidor não responde, ele valida no próprio celular, mostra o selo "sem internet" e guarda as leituras, que sobem quando a rede volta. Cada portão pode atender só alguns setores, o que limita a entrada dupla entre aparelhos sem rede; a que acontecer mesmo assim vira um conflito com alerta no Grafana ([ADR 38](docs/adr/0038-portaria-offline-com-qr-ed25519.md)). O passo a passo, com o caso do print repassado, está [num diagrama](docs/tecnologias/keycloak-e-seguranca.md#portaria-sem-internet).

## Abertura de vendas sob carga

A reserva tem dois motores, escolhidos por implantação: o script Lua no `redis-core` (padrão) e o lock no Postgres da fase 1, mantido como linha de base. Os testes de carga rodam com k6 dentro do Compose e, no fim, conferem no Postgres que nada foi vendido além da capacidade.

```bash
make load-opening ENGINE=redis      # 2.000 usuários disputando 2.500 ingressos por 40 s
make load-contention ENGINE=redis   # 1.000 compradores pelas mesmas 50 cadeiras
make load-show-page                 # página do show com o cache ligado e desligado
```

Troque `ENGINE=redis` por `ENGINE=postgres` para o motor da fase 1, e rode `make clean up seed` antes de trocar de motor.

| Cenário | Redis + Lua | Postgres + lock |
| --- | --- | --- |
| Abertura: tentativas de reserva respondidas em 40 s | 78.621 | 19.415 |
| Abertura: ingressos vendidos | 2.500 de 2.500 | 2.481 de 2.500 |
| Abertura: latência p99 | 2,98 s | 20,5 s, com 18 timeouts |
| Disputa por cadeira: latência p99 | 283 ms | 1,95 s |
| Venda além da capacidade ou cadeira vendida duas vezes | 0 | 0 |

Com o cache da página do show, o event-service atendeu 2,5 vezes mais leituras (2.475 contra 996 por segundo), com p95 de 117 ms contra 273 ms.

Os números vêm de uma máquina só, de 4 CPUs, com os doze containers e o k6 disputando os mesmos núcleos: o que importa é a comparação, não o valor absoluto. A análise, com o que ficou abaixo da meta, está no [ADR 3](docs/adr/0003-reserva-com-lua-no-redis.md).

### Portaria, cupom, consumidor lento e geração dos ingressos

```bash
make load-gate-prepare load-gate   # 30 mil check-ins em 10 portões, 5% de leituras repetidas
make load-coupon                   # mil compradores disputando um cupom de 100 usos
make load-consumer-lag             # pico de pedidos com o analytics-service parado
make load-render                   # vazão da fila tickets.render com 1, 2 e 4 workers
```

| Cenário | Resultado |
| --- | --- |
| Portaria: 30 mil ingressos a 150 leituras/s | 30.000 entradas, 1.500 repetidas barradas, nenhuma entrada dupla; p99 de 145 ms (meta: 200 ms) |
| Cupom de 100 usos, mil compradores ao mesmo tempo | exatamente 100 pedidos com o cupom; 900 recusados como esgotado |
| 9.285 pedidos em 60 s com o analytics parado | lag de até 18 mil mensagens, de volta à linha de base 292 s depois; relatório igual ao banco |
| Geração dos PDFs com 1, 2 e 4 workers | 16,1, 26,8 e 40,6 pedidos por segundo |

Cada cenário cria os próprios dados pela API e confere as invariantes no banco no fim. O passo a passo e a análise de cada um estão em [load-tests/README.md](load-tests/README.md).

## Caos

```bash
make chaos EXP=todos   # ou um por vez: notificacao-fora, pagamento-recusando, estorno-falhando, pedidos-fora,
                       # portaria-sem-consumir, redis-core-reiniciado, postgres-lento, mensagem-malformada
```

Cada experimento provoca uma falha no ambiente no ar, confere sozinho o resultado e devolve o ambiente ao que era:

| Falha | O que aconteceu |
| --- | --- |
| serviço de e-mail fora por 5 minutos | as compras seguiram; ao voltar, os e-mails saíram, nenhum repetido |
| 30% dos pagamentos recusados | as sagas compensaram e só os pagos baixaram o estoque |
| todos os estornos falhando | cinco tentativas com espera crescente, pedido em REFUND\_FAILED, alerta por e-mail; o produtor reprocessou |
| order-service fora no dia do show | a portaria seguiu validando com a cópia local dos ingressos |
| consumidor de `order.events` derrubado | o lag subiu e zerou ao voltar, sem duplicar nada |
| `redis-core` reiniciado no meio da abertura de vendas | o estado voltou pelo AOF e nenhuma venda passou da capacidade |
| Postgres com 500 ms de latência | pedidos de 7,6 s sem nenhum erro; o trace apontou o banco e o alerta de latência disparou |
| mensagem que não é JSON em `order.events` | foi para a DLT, os consumidores seguiram e o alerta chegou |

Os detalhes e os dois achados que viraram correção (um erro de conexão que derrubava serviços Node quando o Postgres reiniciava, e o SLO de latência que faltava) estão em [docs/projeto.md](docs/projeto.md#caos).

## A compra pela API

`make smoke` faz uma compra como um comprador faria, passando pelo gateway:

1. consulta a disponibilidade de um show em venda (`GET /api/v1/availability/{showId}`);
2. reserva um ingresso de pista (`POST /api/v1/reservations`), que fica segurado por 10 minutos;
3. fecha a compra (`POST /api/v1/orders`): o pedido nasce PENDING, e a saga segue pelo Kafka: o payment-mock autoriza o pagamento, o inventory confirma a reserva e o order-service emite o ingresso;
4. acompanha o pedido até CONFIRMED, confere que o estoque baixou e que os traces chegaram completos ao Tempo.

O trace do pedido atravessa o Kafka: do gateway ao order-service, dele ao payment-mock e ao inventory pelos comandos da saga, e ao analytics pelos eventos do pedido. São 5 serviços e 67 spans em 250 ms, do clique em pagar ao pedido confirmado:

![Trace da saga de compra no Tempo: api-gateway, order-service, payment-mock, inventory-service e analytics-service](docs/img/trace-saga.png)

O que garante que a compra é correta sob disputa está nos testes, que rodam contra bancos reais:

| Cenário | Resultado |
| --- | --- |
| 200 compradores reservam ao mesmo tempo 50 ingressos de pista | exatamente 50 reservas; o banco nunca fica com contador negativo |
| 100 compradores disputam as mesmas 4 cadeiras | uma reserva leva as quatro; as outras 99 não seguram nenhuma |
| 30 reservas simultâneas do mesmo CPF | exatamente 4 ingressos, o limite por CPF |
| 40 compradores reservam e fecham a compra de 15 ingressos | 15 pedidos confirmados e 15 ingressos emitidos |
| 20 cliques simultâneos em "comprar" para a mesma reserva | um pedido só, cobrado uma vez |
| inventory fora do ar no meio do checkout | o pedido fica pendente e é concluído depois, sem cobrar de novo |

## O trace de ponta a ponta

Um clique na loja gera um trace que atravessa o gateway e o event-service até o MongoDB, visível no Tempo (foi o critério de pronto da fase 0).

Abra a loja, clique num show e depois abra o Grafana em **Explore > Tempo > Search**. O trace começa no navegador (`lotou-web`), passa pelo `api-gateway`, chega ao `event-service` e termina na consulta ao MongoDB:

![Trace no Tempo: lotou-web, api-gateway, event-service e MongoDB](docs/img/trace-tempo.png)

Como funciona:

- o **Angular** usa o OpenTelemetry Web SDK: cada chamada à API ganha um span e leva o cabeçalho `traceparent`;
- os **serviços Java** (api-gateway, inventory-service e order-service) rodam com o Java agent do OpenTelemetry, que continua o trace sem código de instrumentação e cobre HTTP, JDBC e Hibernate;
- o **event-service** usa a auto-instrumentação do Node, que cobre o HTTP e o driver do MongoDB;
- todos exportam por OTLP para o **OTel Collector**, que mascara CPF e e-mail antes de repassar ao Tempo, ao Prometheus e ao Loki. Os logs saem em JSON com `trace_id`, então dá para ir do log ao trace.

`make smoke` confere os traces pela linha de comando, e o CI repete a conferência a cada push.

O Collector faz **tail sampling**: guarda todo trace com erro ou acima de 500 ms, todos os do `make smoke` e dos testes ponta a ponta, e 10% do resto (`TRACE_SAMPLE_PERCENT=100` guarda tudo, para depurar).

## Dashboards, alertas e SLO

O Grafana (http://localhost:3000, pasta **Lotou**) já vem com seis dashboards: abertura de vendas ao vivo, portaria ao vivo, negócio, RED por serviço com o SLO do checkout, mensageria (lag do Kafka, filas, DLQs, DLTs e outbox) e Redis e cache. As métricas de Postgres, Redis, MongoDB, Kafka e RabbitMQ são lidas pelo próprio Collector, sem um exporter por banco.

![Dashboard de mensageria no Grafana durante um teste de carga: lag zero em todos os grupos de consumidores, mensagens publicadas por tópico do Kafka subindo na abertura de vendas, nenhuma mensagem nas DLQs e DLTs e o outbox sem atraso](docs/img/grafana-mensageria.png)

São treze alertas, com e-mail no Mailpit (http://localhost:8025, para `plantao@lotou.test`), cada um com o link do dashboard que ajuda a investigar ([ADR 35](docs/adr/0035-slos-burn-rate-e-alertas-no-grafana.md)):

- **invariantes**, consultadas direto nos bancos com um usuário só de leitura: venda além da capacidade, entrada dupla, entrada indevida pela portaria sem internet, saga presa (pedido em PENDING há mais de 15 minutos) e reembolso que falhou;
- **SLOs do checkout**: 99,5% das reservas e dos pedidos sem erro 5xx e 99% deles abaixo de 1 s, em 30 dias, com alerta de burn rate em janelas múltiplas (14,4 vezes em 1 h e 5 min; 6 vezes em 6 h e 30 min), e a portaria lenta (p99 do check-in acima de 200 ms);
- **mensageria**: consumidor atrasado em `order.events`, mensagem numa DLQ do RabbitMQ e mensagem nova numa DLT do Kafka.

Os alertas já pegaram um incidente de verdade durante o desenvolvimento: com o Postgres reiniciado, o payment-mock caiu, e o e-mail "Saga presa" chegou com 626 pedidos parados. A causa (uma conexão que cai no meio da transação derrubava o processo) foi corrigida, e os serviços agora voltam sozinhos se o processo cair.

`make seed-vendas` gera atividade de demonstração pela API (compras, cupons, cancelamentos e entradas na portaria), para os dashboards, o painel e o financeiro não começarem vazios.

## Arquitetura

![Arquitetura do Lotou: navegador, gateway, sete serviços, Kafka, RabbitMQ, os bancos e a observabilidade](docs/img/arquitetura.svg)

Uma compra atravessa quase tudo isso. A parte em que o comprador espera termina na reserva; o pagamento e o ingresso seguem por mensagens:

![Uma compra em 23 passos: a reserva no Redis com o comprador esperando, o pedido criado na hora, a saga de pagamento e de confirmação da reserva pelo Kafka, e a geração do PDF e o e-mail pelo RabbitMQ](docs/tecnologias/img/compra.png)

**Para entender cada tecnologia** (o que ela faz aqui, por que foi escolhida e onde está no código, com diagramas), veja [`docs/tecnologias/`](docs/tecnologias/): [Kafka](docs/tecnologias/kafka.md), [RabbitMQ](docs/tecnologias/rabbitmq.md), [Redis](docs/tecnologias/redis.md), [MongoDB](docs/tecnologias/mongodb.md), [Postgres](docs/tecnologias/postgres.md), [Keycloak e segurança](docs/tecnologias/keycloak-e-seguranca.md) e [observabilidade](docs/tecnologias/observabilidade.md).

Todos os serviços validam o JWT com as chaves públicas do Keycloak e exportam traces, métricas e logs por OTLP para o OTel Collector, que mascara CPF e e-mail antes de repassar ao Tempo, ao Prometheus e ao Loki.

Fora o caminho do usuário, os serviços se falam pelo Kafka: **fatos de domínio** (`OrderConfirmed`, `LotSoldOut`) e **comandos da saga** (`AuthorizePayment`, `ConfirmReservation`), sempre gravados num outbox na mesma transação da mudança ([ADR 1](docs/adr/0001-kafka-para-eventos-de-dominio.md), [ADR 8](docs/adr/0008-outbox-transacional.md)). Os contratos de todas as mensagens estão em JSON Schema em [`contracts/`](contracts/). A única chamada síncrona entre serviços é a leitura da reserva ao criar o pedido: o comprador precisa saber na hora se ela ainda vale ([ADR 6](docs/adr/0006-reserva-sincrona-pagamento-assincrono.md)).

Durante a venda, o `redis-core` decide a reserva, e o Postgres recebe o resultado por um Redis Stream escrito no mesmo script ([ADR 26](docs/adr/0026-redis-como-fonte-da-verdade-durante-a-venda.md)). Os dois Redis têm políticas de memória opostas: o cache pode descartar chaves, o estoque não ([ADR 10](docs/adr/0010-duas-instancias-de-redis.md)). A arquitetura completa, com os nove serviços, Kafka e RabbitMQ, está em [`docs/projeto.md`](docs/projeto.md#arquitetura).

### Serviços

| Pasta | Stack | Responsabilidade |
| --- | --- | --- |
| [`apps/web`](apps/web) | Angular 22 | loja (busca, show, fila, checkout com mapa de cadeiras, cupom, meus ingressos e cancelamento), painel do produtor e portaria |
| [`services/api-gateway`](services/api-gateway) | Java 21, Spring Cloud Gateway, Redis | roteamento, validação do JWT e rate limit da compra |
| [`services/event-service`](services/event-service) | Node, NestJS 12, MongoDB, Redis, Kafka | shows, locais, setores e busca, com cache e rate limit; publica o catálogo |
| [`services/inventory-service`](services/inventory-service) | Java 21, Spring Boot 4, Redis, Kafka, Postgres | lotes, disponibilidade, reservas, fila virtual e mapa de assentos ao vivo |
| [`services/order-service`](services/order-service) | Java 21, Spring Boot 4, Kafka, Postgres | pedidos, ingressos, taxa e cupons, e as sagas de compra e de reembolso |
| [`services/checkin-service`](services/checkin-service) | Node, NestJS 12, Postgres, Redis, Kafka | portaria: confere o QR e barra a entrada dupla, com cópia local dos ingressos |
| [`services/payment-mock`](services/payment-mock) | Node, NestJS 12, Kafka, Postgres | gateway de pagamento simulado: recusa, estorno e latência configuráveis |
| [`services/analytics-service`](services/analytics-service) | Python 3.13, FastAPI, Kafka, MongoDB, Redis | vendas, relatório financeiro e pedidos de cada show para o produtor, com replay; painel ao vivo por WebSocket |
| [`services/notification-service`](services/notification-service) | Python 3.13, FastAPI, Kafka, RabbitMQ | PDF dos ingressos com QR code, relatório financeiro em PDF e e-mails, com retry e DLQ |

Cada pasta tem seu README, com a API, a estrutura e os comandos.

### Estrutura do repositório

```
lotou/
├── apps/web/                # Angular (loja)
├── services/
│   ├── api-gateway/         # Java
│   ├── event-service/       # Node
│   ├── inventory-service/   # Java
│   ├── order-service/       # Java
│   ├── payment-mock/        # Node
│   ├── analytics-service/   # Python
│   └── notification-service/ # Python
├── contracts/               # JSON Schema de cada mensagem do Kafka, com exemplos
├── infra/
│   ├── docker-compose.yml   # o ambiente inteiro
│   ├── otel-collector.yaml  # pipeline de telemetria e máscara de dados pessoais
│   ├── keycloak/            # realm importado na subida
│   └── postgres/            # criação dos bancos
├── seed/                    # locais e shows fictícios
├── e2e/                    # testes ponta a ponta com Playwright, contra o ambiente no ar
├── load-tests/              # testes de carga com k6 e conferência das invariantes
├── scripts/                 # smoke, experimentos de caos e o gerador do diagrama da arquitetura
├── docs/
│   ├── projeto.md           # produto, regras de negócio e arquitetura
│   ├── tecnologias/         # cada tecnologia explicada, com diagramas
│   └── adr/                 # decisões de arquitetura
├── .github/workflows/       # CI com filtro de caminho por serviço
├── compose.yaml             # ponto de entrada do Docker Compose
└── Makefile
```

É um monorepo com pastas simples: cada serviço usa a ferramenta nativa da sua linguagem e pode ser construído sozinho ([ADR 20](docs/adr/0020-monorepo-com-pastas-simples.md)).

## O que já dá para ver no código

- **Reserva atômica em Lua.** Um script confere idempotência, fila, cota do CPF, lote e estoque, e só então segura tudo, grava o stream para o Postgres e avisa o mapa ao vivo; ou segura tudo, ou nada ([`reserve.lua`](services/inventory-service/src/main/resources/redis/reserve.lua)). O motor com lock no Postgres da fase 1 passa pelos mesmos testes ([`PostgresReservationEngine`](services/inventory-service/src/main/java/br/com/lotou/inventory/reservation/PostgresReservationEngine.java)).
- **Postgres alimentado por stream, sem perder nem duplicar.** Cada entrada leva o estado final e a posição no stream; reaplicar não muda nada, e entradas de uma instância que caiu são assumidas por outra ([`ReservationProjection`](services/inventory-service/src/main/java/br/com/lotou/inventory/redis/ReservationProjection.java)). Se o Redis perder os dados, o estoque é recarregado do Postgres.
- **Fila virtual justa.** Quem entra na sala de espera recebe uma posição sorteada na abertura, e o checkout admite N pessoas por segundo ([ADR 13](docs/adr/0013-fila-virtual-so-em-shows-de-alta-demanda.md)).
- **Cache que não derruba a leitura.** Dois níveis, proteção contra stampede, cache negativo e jitter; se o Redis cair, a leitura vai ao MongoDB.
- **Regras de negócio isoladas e testadas sem banco.** Virada de lote por esgotamento ou por data, devolução ao lote em venda e pausa ([`SectorLots`](services/inventory-service/src/main/java/br/com/lotou/inventory/lot/SectorLots.java)); capacidade e publicação de show ([`show-rules.ts`](services/event-service/src/shows/show-rules.ts)).
- **Transições de estado numa tabela única por entidade.** Show, lote, reserva, pedido e ingresso: o que não está na tabela é recusado e registrado em log.
- **Saga com compensação.** O order-service guarda o passo de cada pedido e reage às respostas e aos fatos do inventory em qualquer ordem; pagamento recusado devolve os ingressos, reserva expirada depois do pagamento estorna, e um passo sem resposta é repetido ou conferido no inventory ([`PurchaseSaga`](services/order-service/src/main/java/br/com/lotou/order/saga/PurchaseSaga.java)).
- **Outbox em três bancos.** No Postgres do order-service e do payment-mock, gravado com a mudança; no inventory, por trigger, para nenhum dos dois motores de reserva esquecer de publicar; no MongoDB do event-service, com transações Kafka para um relay atrasado não publicar uma versão velha ([ADR 8](docs/adr/0008-outbox-transacional.md), [ADR 29](docs/adr/0029-outbox-do-event-service-no-mongodb.md)).
- **Read models que se reconstroem sem parar.** O replay monta uma geração nova a partir do começo dos tópicos e troca o ponteiro de uma vez; o painel responde o tempo todo ([ADR 30](docs/adr/0030-replay-dos-read-models.md)).
- **E-mail que não se perde.** O ingresso passa do Kafka para o RabbitMQ só depois da confirmação do broker; uma falha de envio tenta de novo em 10 s, 1 min e 5 min, por filas com TTL, e a quarta falha vai para a DLQ, de onde volta com um comando ([ADR 2](docs/adr/0002-rabbitmq-para-ingressos-e-e-mails.md)).
- **Limite exato sob disputa, sem Redis.** O uso do cupom é contado com um `UPDATE` condicional na transação que cria o pedido: 12 compradores disputando 3 usos, exatamente 3 levam ([ADR 33](docs/adr/0033-uso-do-cupom-contado-no-postgres.md)).
- **Entrada dupla barrada.** Na portaria, um `SET NX` no Redis decide qual portão chegou primeiro e uma constraint única no Postgres tem a palavra final; com 10 portões lendo o mesmo ingresso, 1 entra ([`checkin.service.ts`](services/checkin-service/src/checkin/checkin.service.ts)).
- **Reembolso em massa com vazão.** Cancelar um show põe os pedidos numa fila no Postgres, e um job começa N estornos por segundo ([ADR 34](docs/adr/0034-reembolso-em-massa-com-fila-e-vazao.md)).
- **QR que a portaria confere sem banco, e sem internet.** O código do ingresso é assinado com Ed25519: a portaria confere com a chave pública, que não serve para criar ingresso, e um QR forjado é recusado antes de qualquer consulta. Sem rede, o leitor valida contra a lista do show no aparelho e envia as leituras depois; a entrada dupla que isso permite vira um conflito registrado, com alerta ([ADR 38](docs/adr/0038-portaria-offline-com-qr-ed25519.md)).
- **Tempo real com várias instâncias.** Cada métrica do painel é calculada uma vez por segundo por show, por quem ganha a disputa daquele segundo no Redis, e todas as instâncias repassam aos seus WebSockets ([ADR 32](docs/adr/0032-painel-ao-vivo-com-varias-instancias.md)).
- **Última defesa no banco.** Um `CHECK` impede contador de estoque negativo, e um índice único parcial impede dois ingressos ativos para a mesma cadeira ([ADR 4](docs/adr/0004-constraint-unica-de-show-e-assento.md)).
- **Idempotência.** Todo POST que cria recurso exige `Idempotency-Key`; requisições simultâneas com a mesma chave criam um único recurso.
- **Defesa em profundidade.** O gateway valida o JWT e cada serviço valida de novo; as rotas são fechadas por padrão, e as chamadas entre serviços usam contas de serviço ([ADR 21](docs/adr/0021-servicos-revalidam-o-jwt.md)).
- **Jobs seguros em várias instâncias.** Expiração de reservas e retomada de pedidos travam a linha no banco e conferem a condição de novo; carga do estoque, sorteio e admissão da fila usam lock no Redis com token e liberação em Lua, e o script confere a condição de novo.
- **Contrato de API previsível.** Erros em Problem Details (RFC 9457) com o `traceId` da requisição, paginação por cursor, IDs em UUID v7 e dinheiro em centavos.
- **Dados pessoais protegidos.** O CPF só é gravado como HMAC com chave secreta ([ADR 24](docs/adr/0024-cpf-como-hmac-e-limite-por-cpf-no-banco.md)), e o Collector mascara CPF e e-mail em traces, métricas e logs.
- **Datas corretas.** Tudo é gravado em UTC e exibido no fuso do local; o filtro por data usa o dia no fuso do show.

## Testes

```bash
make test
```

| Onde | O que roda |
| --- | --- |
| event-service | testes unitários das regras de domínio e testes de integração da aplicação inteira contra MongoDB e Redis reais (Testcontainers) |
| api-gateway | regras de acesso e roteamento, rate limit num Redis real e um teste com um Keycloak real (Testcontainers) usando o mesmo realm do Compose |
| inventory-service | regras de lote sem banco; testes de concorrência, de ciclo das vendas, de API, da fila e da reconstrução do Redis num Postgres e num Redis reais (Testcontainers), cada cenário contra os dois motores de reserva |
| order-service | a saga de compra passo a passo e a de reembolso (falhas, reprocessamento e show cancelado) com Kafka e Postgres reais e dublês dos outros participantes; cupons sob disputa; o checkout e o cancelamento de ponta a ponta com o inventory-service de verdade (a imagem Docker dele), incluindo 30% de pagamentos recusados |
| checkin-service | assinatura do QR (Ed25519 e o HMAC antigo), pacote offline e sincronização das leituras feitas sem internet, regras da portaria, 10 portões disputando o mesmo ingresso (com e sem Redis) e a cópia local pelo Kafka, contra Postgres, Redis e Kafka reais |
| payment-mock | decisões, estornos, idempotência e DLT, contra Postgres e Kafka reais |
| analytics-service | read models, idempotência, chegada fora de ordem e o replay comparando a geração nova com a anterior, contra MongoDB e Kafka reais; o painel ao vivo com duas instâncias, medindo o evento chegando em menos de 2 s |
| notification-service | PDF e QR, prioridade, deduplicação, retry e DLQ (com a requeue) e serviço parado sem perder mensagem, contra Kafka, RabbitMQ, Redis e Mailpit reais |
| contratos | cada mensagem publicada é conferida contra o JSON Schema de `contracts/`, e o CI confere os exemplos |
| web | testes unitários de estado, componentes, login, leitor de SSE, mapa de cadeiras, cupom, cancelamento, leitor da portaria e telas do produtor |
| ambiente | `make smoke`: Compose de pé, seed, uma compra de ponta a ponta pela saga, cancelamento com reembolso, portaria barrando a segunda entrada e os traces no Tempo |
| navegador | `make e2e`: Playwright na loja de verdade, com login no Keycloak: compra de pista com cupom (desconto, taxa e total conferidos), cadeira escolhida no mapa, cancelamento até o reembolso, cupom e financeiro no painel do produtor e a portaria no celular liberando, barrando a segunda entrada e recusando um código adulterado ([`e2e/`](e2e/README.md)) |

Os testes de integração usam as dependências reais, não mocks de banco. No GitHub Actions cada serviço tem seu workflow, que só roda quando a pasta dele muda; um workflow à parte sobe o ambiente inteiro numa máquina limpa.

## Decisões de arquitetura

As decisões ficam em [`docs/adr/`](docs/adr/), escritas no momento em que entram no código. Todas as decisões previstas estão resumidas em [`docs/projeto.md`](docs/projeto.md#decisões-de-arquitetura-adrs).

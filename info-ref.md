# Relatorio Tecnico de Arquitetura - DHCP Sentinel

## 1. Escopo analisado

Este relatorio descreve a arquitetura tecnica do projeto **DHCP Sentinel**, uma aplicacao local para deteccao proativa de servidores DHCP rogue em rede local. O documento foi elaborado a partir do codigo-fonte atual do repositorio, da especificacao funcional em `PRD.md`, da documentacao operacional existente e da implementacao efetiva da V1.

O escopo analisado cobre:

- servico central `core` em FastAPI, executado em container Docker;
- sensor host-side `sensor`, executado nativamente no host para interacao direta com Scapy e BPF;
- interface web servida pelo proprio `core`;
- persistencia local em SQLite;
- configuracao centralizada em `data/config/detector.yml`;
- fluxo de varredura manual e recorrente via `watchdog`;
- testes automatizados disponiveis no repositorio.

Arquivos-base considerados na analise:

- `core/app/main.py`
- `core/app/config.py`
- `core/app/classifier.py`
- `core/app/repository.py`
- `core/app/database.py`
- `core/app/models.py`
- `sensor/app/service.py`
- `sensor/app/runtime.py`
- `sensor/app/scanner.py`
- `sensor/app/transport.py`
- `core/static/index.html`
- `core/static/app.js`
- `docker-compose.yml`
- `scripts/bootstrap.sh`
- `scripts/run-scan.sh`
- `data/config/detector.yml`

## 2. Visao geral da arquitetura

A arquitetura implementada e **hibrida** e segue a decisao central definida no PRD: a parte de rede de baixo nivel fica no host, enquanto a parte de consolidacao, persistencia e interface opera em container.

Topologia logica:

```text
+---------------------------------------------------------------+
| Host local (macOS foco inicial)                               |
|                                                               |
|  +--------------------+           HTTP localhost              |
|  | dhcp-sensor-host   |  POST /api/v1/ingest                  |
|  | FastAPI + Scapy    |-----------------------------------+   |
|  |                    |                                   |   |
|  | - DHCPDISCOVER     |                                   v   |
|  | - captura OFFER    |                       +---------------------------+
|  | - watchdog         |                       | detector-core             |
|  | - spool local      |                       | FastAPI + SQLite + UI     |
|  +--------------------+                       |                           |
|            |                                  | - classificacao           |
|            | BPF / interface de rede          | - eventos rogue           |
|            v                                  | - dashboard               |
|      Rede local                               | - logs estruturados       |
|                                               +---------------------------+
+---------------------------------------------------------------+
```

Responsabilidades macro:

- `sensor`: emite a sondagem DHCP, observa respostas, normaliza dados, envia para o core e executa o agendador recorrente.
- `core`: carrega configuracao, classifica respostas contra a lista de confianca, persiste execucoes, gera eventos e serve API/UI.
- `SQLite`: armazena historico de scans, respostas e eventos.
- `UI`: apresenta estado operacional, whitelist, ledger de execucoes, eventos recentes e controles de scan/watchdog.

A motivacao arquitetural e correta para macOS: Scapy precisa de acesso nativo ao host e a dispositivos `/dev/bpf*`, o que inviabiliza uma containerizacao integral do sensor com a mesma simplicidade operacional.

## 3. Stack tecnologica

### Backend e servicos

- Python 3.x
- FastAPI `0.115.12`
- Uvicorn `0.34.0`
- Pydantic `2.10.6`
- PyYAML `6.0.2`

### Sensor e transporte

- Scapy `2.5.0`
- Requests `2.32.3`
- Threads nativas Python para o `watchdog`

### Persistencia e arquivos locais

- SQLite via modulo padrao `sqlite3`
- logs estruturados em JSON line file
- spool local baseado em arquivos JSON no filesystem

### Frontend

- HTML estatico servido pelo FastAPI
- JavaScript vanilla em `core/static/app.js`
- CSS customizado em `core/static/base.css` e `core/static/dashboard.css`
- fontes remotas Google Fonts: `IBM Plex Mono` e `Space Grotesk`

### Empacotamento e orquestracao local

- Docker
- Docker Compose
- shell scripts Bash para bootstrap e operacao

### Testes

- Pytest
- FastAPI TestClient
- monkeypatch para isolar scanner/transporte em testes do sensor

## 4. Estrutura de componentes

### 4.1 Core (`core/app`)

O `core` concentra a logica de produto e o estado persistido.

#### `main.py`

Papel:

- inicializar configuracao e conexao com banco no startup da aplicacao;
- montar a API HTTP;
- servir os assets da UI;
- expor endpoints de leitura do dashboard e ingestao do sensor.

Decisoes relevantes:

- uso de `lifespan` para bootstrap do estado da aplicacao;
- `AppState` singleton em memoria com `config`, `repository` e `log_path`;
- CORS aberto (`allow_origins=["*"]`), suficiente para localhost, mas frouxo para qualquer exposicao remota;
- pagina raiz com headers de `no-store` para reduzir problemas de cache de assets.

#### `config.py`

Papel:

- modelar a configuracao com Pydantic;
- validar e normalizar campos;
- resolver paths relativos para dados, log e snapshot;
- gravar snapshot da configuracao carregada.

Pontos importantes:

- `trusted_list_version` e normalizada para string;
- `sensor.default_mode` ja contempla `live`, `fixture` e `watchdog`;
- `watchdog_interval_seconds` e validado com minimo de `1` segundo;
- a configuracao e lida no startup e nao possui hot reload.

#### `classifier.py`

Papel:

- comparar respostas DHCP observadas com a whitelist de servidores confiaveis.

Modos implementados:

- `lenient`: qualquer identificador coincidente ja promove a resposta a `trusted`;
- `strict`: exige correspondencia total dos identificadores presentes na entrada confiavel;
- caso haja correspondencia parcial em `strict` com identificadores ausentes no pacote observado, a resposta vira `anomaly`;
- caso nao haja match, a resposta vira `suspect`.

Essa escolha evita falso positivo agressivo em ambientes com metadados incompletos, mas cria um comportamento relevante: a qualidade da whitelist impacta diretamente a sensibilidade do detector.

#### `repository.py`

Papel:

- persistir scans, respostas classificadas e eventos;
- agregar metricas de dashboard;
- recuperar historico recente.

Responsabilidades internas:

- gerar `run_id`, `response_id` e `event_id` em UUID;
- calcular `duration_ms`;
- consolidar contadores `trusted`, `suspect`, `anomaly`;
- criar evento `rogue_dhcp_detected` somente para classificacoes `suspect`.

A decisao atual e pragmatica: anomalias tecnicas nao viram evento separado, apenas aparecem em contadores e respostas persistidas.

#### `database.py`

Papel:

- abrir a conexao SQLite;
- inicializar o schema sem mecanismo externo de migracao.

O schema e criado via `executescript`, o que simplifica a V1, mas nao oferece versionamento formal de schema.

#### `models.py`

Papel:

- modelar o payload ingerido do sensor;
- modelar respostas observadas;
- modelar o envelope do dashboard;
- definir o contrato da classificacao.

Ha um pequeno resquicio tecnico em `TriggerScanPayload`, que ainda referencia apenas `live` e `fixture`, enquanto o modo `watchdog` foi implementado na API do sensor com um modelo separado. Nao quebra o sistema, mas evidencia uma area de consolidacao futura.

#### `logging_utils.py`

Papel:

- append de eventos estruturados em arquivo JSON line.

Eventos observados no codigo:

- `core_started`
- `scan_ingested`

O projeto privilegia auditabilidade simples em arquivo local, sem dependencia de stack externa de observabilidade.

### 4.2 Sensor (`sensor/app`)

O sensor e o componente operacional de campo. Ele encapsula o contato direto com a rede e com as restricoes do host.

#### `service.py`

Papel:

- expor a API local do sensor;
- inicializar e encerrar o runtime;
- traduzir excecoes tecnicas em respostas HTTP.

Endpoints expostos:

- `GET /health`
- `GET /watchdog/status`
- `POST /watchdog/start`
- `POST /watchdog/stop`
- `POST /scan`

O endpoint `/scan` aceita o modo explicitamente ou usa `sensor.default_mode` da configuracao.

#### `runtime.py`

Papel:

- coordenar o ciclo de vida real do sensor;
- proteger contra concorrencia de scans;
- iniciar/parar o `watchdog`;
- executar flush de spool no startup e apos envio bem-sucedido.

Decisoes relevantes:

- `scan_lock` impede scans simultaneos;
- `watchdog_lock` e `watchdog_thread` controlam a thread recorrente;
- `watchdog_stop_event` sincroniza interrupcao do loop;
- `watchdog` roda sempre `live scan` internamente;
- se `default_mode` for `watchdog`, um `POST /scan` passa a significar "inicie o agendador", nao "rode um ciclo unico".

Estado mantido em memoria para o `watchdog`:

- `running`
- `stop_requested`
- `interval_seconds`
- `autostart`
- `started_at`
- `last_run_started_at`
- `last_run_completed_at`
- `next_run_at`
- `last_error`
- `last_result`
- `iterations`

Essa modelagem e suficiente para UI operacional e troubleshooting basico sem necessidade de um scheduler externo.

#### `scanner.py`

Papel:

- construir o pacote DHCPDISCOVER;
- abrir sniffer Scapy;
- enviar broadcast na interface configurada;
- extrair apenas respostas DHCPOFFER pertinentes ao mesmo `transaction_id`.

Fluxo tecnico:

1. gera `client_mac` aleatorio local-administrado;
2. gera `transaction_id` aleatorio de 32 bits;
3. inicia `AsyncSniffer` na interface configurada;
4. envia `DHCPDISCOVER` em broadcast;
5. aguarda `timeout_seconds`;
6. coleta pacotes capturados;
7. filtra apenas DHCP OFFER com mesmo `xid`;
8. normaliza o payload para o contrato do core.

Pontos relevantes:

- `conf.checkIPaddr = False` evita descarte indevido de respostas DHCP broadcast;
- o codigo depende de privilegios de root no macOS para abrir BPF e operar o sniffing;
- `retries` existe na configuracao e entra no payload, mas nao e usado para repetir scans no scanner atual.

#### `transport.py`

Papel:

- enviar resultados ao core por HTTP local;
- gravar spool local quando o core estiver indisponivel;
- reenviar arquivos acumulados posteriormente.

Decisoes relevantes:

- `spool_scan` salva um JSON completo da execucao em `data/state/spool`;
- `flush_spool` reenvia todos os arquivos `scan-*.json` em ordem lexicografica;
- nao existe retentativa exponencial nem metadado de tentativas por arquivo.

A implementacao privilegia resiliencia simples e transparentemente auditavel.

### 4.3 Frontend (`core/static`)

A UI nao e uma SPA com build separado. Ela e um frontend estatico leve servido pelo proprio `core`.

Arquivos principais:

- `index.html`: estrutura do dashboard;
- `base.css`: tokens e base visual;
- `dashboard.css`: layout, componentes e microinteracoes;
- `app.js`: estado, polling, internacionalizacao e acoes do operador.

Capacidades implementadas:

- dashboard com metricas agregadas;
- visualizacao de eventos recentes e execucoes recentes;
- exibicao da whitelist carregada;
- console operacional em tempo real;
- seletor de idioma `PT-BR` / `EN`;
- controle de `Live Scan` e `Watchdog`;
- feedback visual de hover/click no CTA principal;
- apresentacao do estado do watchdog na interface.

Tradeoff adotado:

- menor complexidade de build e deploy;
- maior acoplamento entre backend e UI;
- ausencia de tipagem forte e modularizacao formal no frontend.

### 4.4 Orquestracao local (`scripts` e Docker)

#### `docker-compose.yml`

A composicao atual sobe apenas o `core`:

- build local a partir de `core/Dockerfile`;
- bind de `./data:/app/data`;
- exposicao da porta `8000`;
- `restart: unless-stopped`.

#### `scripts/bootstrap.sh`

Papel:

- validar prerequisitos (`docker`, `python3`, `curl`);
- criar a virtualenv do sensor;
- instalar dependencias do sensor;
- subir o core com `docker compose up -d --build core`;
- encerrar eventual sensor antigo pelo PID file;
- iniciar o sensor em background via `uvicorn`;
- executar healthchecks de core e sensor.

Esse script implementa, na pratica, o RF-15 do PRD.

#### `scripts/run-scan.sh`

Papel:

- facilitar o acionamento manual do sensor via `curl` local.

Observacao importante:

- o script ainda usa `fixture` como modo default quando nenhum argumento e informado;
- isso sobreviveu como resquicio operacional, apesar da UI ter substituido o `Fixture Drill` por `Watchdog`.

#### `scripts/stop-sensor.sh`

Papel:

- encerrar o processo do sensor por PID salvo em arquivo local.

## 5. Modelo de dados e dominio

### 5.1 Entidades principais

#### Configuracao de servidor confiavel

Representada por `TrustedServer`.

Campos:

- `name`
- `ip`
- `mac`
- `server_identifier`

Uso de negocio:

- define a "lista de verdade" da rede;
- suporta correspondencia por um ou mais identificadores;
- influencia diretamente a estrategia de classificacao.

#### Resposta DHCP observada

Representada por `ObservedDhcpResponse`.

Campos principais:

- `timestamp`
- `interface`
- `source_ip`
- `source_mac`
- `server_identifier`
- `message_type`
- `transaction_id`
- `offered_ip`
- `options`

Uso de negocio:

- materializa a evidencia tecnica capturada na rede;
- e a unidade base da classificacao.

#### Execucao de scan

Representada operacionalmente por `ScanIngestPayload` e persistida na tabela `runs`.

Campos principais:

- `sensor_id`
- `started_at`
- `completed_at`
- `status`
- `interface`
- `timeout_seconds`
- `retries`
- `transaction_id`
- `client_mac`
- `responses`
- `errors`

Uso de negocio:

- registra um ciclo completo de coleta;
- funciona como unidade de auditoria e historico.

#### Classificacao

Representada por `ClassificationResult`.

Valores possiveis:

- `trusted`
- `suspect`
- `anomaly`

Metadados associados:

- `reason`
- `matched_trusted_server`
- `severity`

#### Evento

Persistido na tabela `events`.

Evento atualmente emitido:

- `rogue_dhcp_detected`

Uso de negocio:

- sinaliza um respondente fora da whitelist;
- concentra o payload minimo para investigacao posterior.

### 5.2 Schema persistido em SQLite

#### Tabela `runs`

Papel:

- armazenar o resumo de cada execucao.

Campos de destaque:

- identificacao da execucao (`id`)
- janela temporal (`started_at`, `completed_at`, `created_at`)
- contexto (`interface_name`, `transaction_id`, `client_mac`)
- contadores (`trusted_count`, `suspect_count`, `anomaly_count`)
- performance (`duration_ms`)
- falhas (`errors_json`)

#### Tabela `responses`

Papel:

- armazenar cada resposta DHCP observada e sua classificacao.

Campos de destaque:

- `run_id`
- `source_ip`
- `source_mac`
- `server_identifier`
- `options_json`
- `classification`
- `reason`
- `matched_trusted_server`

#### Tabela `events`

Papel:

- armazenar incidentes estruturados derivados de respostas suspeitas.

Campos de destaque:

- `run_id`
- `response_id`
- `event_type`
- `severity`
- `interface_name`
- `payload_json`

### 5.3 Relacionamentos

```text
runs 1 --- N responses
responses 1 --- 0..1 events
runs 1 --- N events
```

Observacoes:

- um `run` pode nao gerar nenhum evento;
- apenas respostas `suspect` geram evento na implementacao atual;
- integridade referencial e garantida via `FOREIGN KEY` com `ON DELETE CASCADE`.

### 5.4 Modelo de classificacao de dominio

Regras implementadas:

1. se a resposta nao trouxer identificadores suficientes, vira `anomaly`;
2. em `lenient`, qualquer match parcial com item confiavel vira `trusted`;
3. em `strict`, match total dos identificadores conhecidos vira `trusted`;
4. em `strict`, match parcial com dados faltantes vira `anomaly`;
5. sem match, vira `suspect`.

Consequencias praticas:

- `strict` privilegia seguranca e reduz falso negativo, mas pode elevar `anomaly` quando a rede entrega metadados incompletos;
- `lenient` privilegia tolerancia operacional, mas pode aceitar resposta indevida se um identificador isolado estiver reciclado ou mascarado.

## 6. Modulos de API

### Core

#### `GET /api/v1/health`

Retorna:

- status do core;
- timestamp UTC;
- modo de validacao;
- quantidade de servidores confiaveis carregados.

Uso:

- healthcheck operacional;
- validacao de bootstrap.

#### `GET /api/v1/config`

Retorna:

- interface monitorada;
- timeout e retries;
- modo de validacao;
- versao da trusted list;
- configuracao de transporte e sensor;
- whitelist carregada.

Uso:

- introspeccao operacional;
- sincronizacao da UI.

#### `POST /api/v1/ingest`

Recebe o payload produzido pelo sensor, classifica respostas e persiste a execucao.

Responsabilidades:

- validar o schema de entrada;
- classificar cada resposta;
- persistir `run`, `responses` e `events`;
- registrar log estruturado `scan_ingested`.

Retorno:

- `status: stored`
- `run_id`
- contadores agregados
- eventos gerados

Este endpoint e o principal ponto de integracao entre sensor e core.

#### `GET /api/v1/dashboard`

Retorna um envelope consolidado para a UI contendo:

- `metrics`
- `latest_run`
- `recent_runs`
- `recent_events`
- `trusted_servers`
- `config_summary`

E uma API de leitura pronta para um dashboard operacional simples, sem exigir multiplas chamadas complementares para o estado principal da tela.

#### `GET /api/v1/events`

Lista eventos recentes, com limite default de `12` e ordenacao por `rowid DESC`.

#### `GET /api/v1/runs`

Lista execucoes recentes, com limite default de `12` e ordenacao por `created_at DESC`.

#### `GET /`

Serve a interface HTML principal e desabilita cache agressivo no browser.

### Sensor

#### `GET /health`

Retorna:

- status do sensor;
- interface;
- modo default;
- permissao de fixture;
- estado completo do watchdog.

#### `GET /watchdog/status`

Retorna o snapshot do agendador recorrente.

#### `POST /watchdog/start`

Inicia a thread do watchdog se ainda nao estiver ativa. Se ja estiver ativa, retorna o estado corrente.

#### `POST /watchdog/stop`

Solicita encerramento do watchdog e aguarda a thread por tempo limitado.

#### `POST /scan`

Comportamento:

- `mode=live`: executa um ciclo unico de scan real;
- `mode=fixture`: usa fixture local, se permitido;
- `mode=watchdog`: inicia o agendador recorrente;
- sem `mode`: usa `sensor.default_mode`.

Erros mapeados:

- `409` para `scan_in_progress`;
- `403` para `fixture_mode_disabled`;
- `503` para `sensor_not_ready`;
- `500` para falhas tecnicas nao previstas.

## 7. Fluxos de negocio criticos

### 7.1 Bootstrap local

Fluxo:

1. operador executa `./scripts/bootstrap.sh`;
2. o script valida binarios necessarios;
3. cria `data/config`, `data/logs` e `data/state`;
4. copia `config/detector.example.yml` para `data/config/detector.yml` se necessario;
5. cria ou reaproveita `.venv-sensor`;
6. instala dependencias do sensor;
7. sobe o core via Docker Compose;
8. encerra sensor anterior se houver PID conhecido;
9. sobe o sensor em background;
10. valida `/api/v1/health` do core e `/health` do sensor.

Valor tecnico:

- reduz friccao de instalacao;
- padroniza a inicializacao local;
- atende ao requisito de bootstrap unico do PRD.

### 7.2 Scan manual `live`

Fluxo:

1. operador aciona a UI ou `scripts/run-scan.sh live`;
2. o sensor recebe `POST /scan`;
3. `SensorRuntime` valida readiness e lock de concorrencia;
4. `scanner.run_live_scan()` envia `DHCPDISCOVER`;
5. respostas `DHCPOFFER` do mesmo `transaction_id` sao normalizadas;
6. `transport.post_scan()` envia o payload ao core;
7. o core classifica cada resposta contra a whitelist;
8. `Repository.store_run()` persiste resultados;
9. se houver `suspect`, sao gerados eventos `rogue_dhcp_detected`;
10. a UI consulta o dashboard e atualiza metricas, ledger e feed de eventos.

Ponto de atencao:

- este fluxo depende de privilegios adequados no host para Scapy/BPF.

### 7.3 Scan `fixture`

Fluxo:

1. o operador ou teste aciona `mode=fixture`;
2. o sensor le `sensor/fixtures/sample-scan.json`;
3. o payload e completado com defaults de interface, timeout e retries;
4. o restante do pipeline e identico ao de ingestao real.

Uso principal:

- demonstracao controlada;
- teste funcional local;
- validacao de UI e persistencia sem acesso real a rede.

Observacao:

- embora a UI tenha migrado para `watchdog`, o suporte backend a `fixture` continua ativo e e util para QA.

### 7.4 Watchdog recorrente

Fluxo:

1. operador seleciona `Watchdog` na UI ou aciona `POST /watchdog/start`;
2. `SensorRuntime.start_watchdog()` cria uma thread daemon;
3. o loop executa `perform_scan("live", trigger="watchdog")`;
4. ao fim do ciclo, grava timestamps, ultimo resultado e contador de iteracoes;
5. calcula `next_run_at` somando `watchdog_interval_seconds` ao instante atual;
6. aguarda o intervalo ou ordem de parada;
7. `POST /watchdog/stop` sinaliza o evento de parada e sincroniza o encerramento.

Caracteristicas:

- agendador embutido no sensor, sem dependencia de cron;
- evita scans concorrentes pela mesma infraestrutura de lock;
- exposto operacionalmente na UI.

Limitacao:

- alteracoes em `detector.yml` nao recarregam automaticamente o watchdog em runtime; e necessario reiniciar o sensor.

### 7.5 Modo degradado com spool

Fluxo:

1. o scan local e concluido;
2. o envio HTTP ao core falha;
3. `spool_scan()` grava o payload bruto em arquivo JSON;
4. na proxima entrega bem-sucedida ou inicializacao do sensor, `flush_spool()` tenta reenviar os arquivos acumulados;
5. em sucesso, o arquivo e removido.

Valor tecnico:

- desacopla disponibilidade do core da coleta em campo;
- preserva evidencia local mesmo em indisponibilidade temporaria.

Tradeoff:

- ausencia de metrica formal de backlog;
- sem estrategia de retries graduais ou dead-letter.

## 8. Seguranca, isolamento e superficie de risco

### 8.1 Fronteiras de responsabilidade

A separacao mais importante da arquitetura e:

- rede de baixo nivel no host;
- logica de produto e persistencia no container.

Essa separacao reduz complexidade de permissao do core e concentra privilegios no componente que realmente precisa deles.

### 8.2 Exposicao HTTP local

Pontos expostos:

- core em `127.0.0.1:8000`
- sensor em `127.0.0.1:8999`

Risco atual:

- o codigo habilita CORS amplo;
- nao ha autenticacao, autorizacao ou token entre UI, sensor e core;
- para o escopo local de V1 isso e aceitavel, mas nao e uma postura endurecida.

### 8.3 Permissoes elevadas

O maior vetor operacional e o uso de Scapy no macOS.

Impactos:

- o sensor pode exigir execucao com `sudo` para abrir `/dev/bpf*`;
- o watchdog herda esse requisito, pois internamente sempre executa `live scan`.

Implicacao arquitetural:

- qualquer automacao de restart ou scheduler precisa respeitar esse boundary de privilegios;
- isso explica por que o sensor nao foi containerizado junto com o core.

### 8.4 Integridade da whitelist

Como a classificacao depende da lista confiavel, o arquivo `detector.yml` passa a ser um ativo critico.

Riscos:

- lista incompleta gera `suspect` ou `anomaly` indevidos;
- lista permissiva em modo `lenient` pode legitimar respostas improprias.

### 8.5 Persistencia local

Os dados ficam em:

- `data/state/detector.db`
- `data/logs/dhcp-detector.log`
- `data/state/spool/*.json`
- `data/state/config-snapshot.json`

Consequencia:

- boa auditabilidade local;
- superficie simples de backup e inspecao;
- ausencia de criptografia em repouso na V1.

## 9. Observabilidade e operacao

### 9.1 Observabilidade embutida

O projeto combina quatro canais de observabilidade:

- endpoints de health;
- log estruturado em arquivo JSON line;
- banco SQLite com historico e eventos;
- console e paines operacionais na UI.

### 9.2 Log estruturado

Eventos observados:

- inicializacao do core;
- ingestao de scan com contadores e eventos gerados.

O formato e simples o suficiente para parsing por ferramentas externas no futuro.

### 9.3 Dashboard operacional

A UI exibe:

- estado de core e sensor;
- metricas agregadas;
- whitelist de servidores confiaveis;
- eventos recentes;
- execucoes recentes;
- estado do watchdog;
- console com mensagens operacionais traduzidas.

A escolha por uma UI servida pelo core reduz tempo de bootstrap e mantem o produto demonstravel com uma unica porta HTTP.

### 9.4 Arquivos de estado e suporte

Artefatos operacionais relevantes:

- `data/state/sensor-service.pid`: controle do processo do sensor;
- `data/logs/sensor-service.log`: stdout/stderr do sensor em background;
- `data/state/spool`: backlog de scans nao entregues.

### 9.5 Limites da observabilidade atual

Lacunas reais:

- nao ha tracing distribuido;
- nao ha correlacao formal entre logs do sensor e do core por `run_id` antes da ingestao;
- nao ha metricas Prometheus;
- nao ha dashboards historicos alem do recorte entregue pela API.

## 10. Dependencias declaradas

### Core (`core/requirements.txt`)

- `fastapi==0.115.12`
- `uvicorn==0.34.0`
- `pydantic==2.10.6`
- `PyYAML==6.0.2`

Leitura arquitetural:

- dependencias minimas;
- sem ORM, sem fila, sem biblioteca de auth;
- alinhado ao objetivo de simplicidade da V1.

### Sensor (`sensor/requirements.txt`)

- `fastapi==0.115.12`
- `uvicorn==0.34.0`
- `pydantic==2.10.6`
- `PyYAML==6.0.2`
- `requests==2.32.3`
- `scapy==2.5.0`

Leitura arquitetural:

- stack pequena e suficiente;
- `requests` cobre a integracao local com o core;
- `scapy` e o principal diferenciador tecnico do sensor.

### Desenvolvimento

O repositorio tambem possui `requirements-dev.txt`, mas a estrategia de testes observada no projeto e baseada principalmente em `pytest` e dependencias das virtualenvs locais.

## 11. Infra, build e deploy local

### 11.1 Docker Compose

A infraestrutura empacotada cobre apenas o core, o que e uma decisao correta para o contexto macOS.

Beneficios:

- build reproduzivel do componente central;
- separacao entre runtime privilegiado do sensor e runtime web/persistencia;
- simplificacao da distribuicao no GitHub.

### 11.2 Core em container

`core/Dockerfile` prepara um runtime Python simples para executar o FastAPI em Uvicorn.

Papel do container:

- servir API/UI;
- acessar a pasta `data` montada pelo host;
- persistir SQLite e logs no filesystem compartilhado.

### 11.3 Sensor no host

O sensor fica fora do Compose por tres razoes praticas:

- acesso a BPF/interfaces no macOS;
- necessidade eventual de `sudo`;
- menor risco de abstrair em excesso a camada de rede.

### 11.4 Restart e recarga de configuracao

Comportamento atual:

- alterar `data/config/detector.yml` nao exige rebuild de imagem;
- exige restart do core e/ou do sensor para recarga da configuracao;
- nao existe watch de arquivo nem hot reload.

### 11.5 Modo de falha conhecido

Falha recorrente no macOS:

- `Permission denied: could not open /dev/bpf0`

Interpretacao tecnica:

- a aplicacao esta correta ao usar Scapy, mas o processo do sensor nao tem privilegio suficiente para captura/injecao.

## 12. Testes e cobertura atual

### 12.1 `tests/test_classifier.py`

Cobre:

- aceitacao `lenient` com match parcial;
- classificacao `anomaly` em `strict` com identificadores insuficientes;
- classificacao `suspect` para servidor desconhecido.

Valor:

- garante o nucleo da regra de negocio de classificacao.

### 12.2 `tests/test_ingest_api.py`

Cobre:

- ingestao de payload fixture pelo core;
- persistencia da execucao;
- disponibilidade do dashboard apos ingestao;
- isolamento de banco/configuracao em arquivo temporario para nao contaminar o estado local.

Valor:

- valida o pipeline principal de API do core.

### 12.3 `tests/test_sensor_watchdog.py`

Cobre:

- start/stop/status do watchdog;
- respeito ao `default_mode=watchdog` no endpoint `/scan`;
- uso de `monkeypatch` para simular `run_live_scan`, `post_scan` e `flush_spool`.

Valor:

- garante a semantica do scheduler recorrente sem depender de rede real.

### 12.4 Lacunas de teste

Ainda faltam testes para:

- scanner real com Scapy e parsing de pacotes;
- spool com falha de rede e reenvio posterior;
- persistencia e ordenacao de eventos em cenarios com alto volume;
- consistencia da UI em browser real;
- regressao de i18n no frontend;
- comportamento do sensor sob erros de permissao no host.

## 13. Configuracoes por ambiente

### 13.1 Arquivo central

`data/config/detector.yml` governa todo o comportamento operacional relevante.

Campos principais:

- `interface`
- `timeout_seconds`
- `retries`
- `validation_mode`
- `trusted_list_version`
- `trusted_dhcp_servers`
- `logging.*`
- `transport.*`
- `sensor.host`
- `sensor.port`
- `sensor.allow_fixture_mode`
- `sensor.default_mode`
- `sensor.watchdog_interval_seconds`
- `sensor.watchdog_autostart`
- `storage.database_path`
- `storage.snapshot_path`

### 13.2 Impacto operacional dos parametros

#### Rede e coleta

- `interface`: define onde Scapy envia/captura;
- `timeout_seconds`: controla a janela de sniffing apos o broadcast;
- `retries`: hoje documenta intencao operacional, mas ainda nao gera repeticao real do scan.

#### Classificacao

- `validation_mode`: altera sensibilidade e criterio de confianca;
- `trusted_dhcp_servers`: define a whitelist efetiva;
- `trusted_list_version`: ajuda a auditar com qual lista cada evento foi gerado.

#### Sensor

- `default_mode`: controla o comportamento default do endpoint `/scan` e da UI;
- `watchdog_interval_seconds`: regula o periodo entre ciclos recorrentes;
- `watchdog_autostart`: inicia automaticamente o watchdog no startup do sensor.

#### Persistencia e auditoria

- `logging.path`: destino do log estruturado;
- `storage.database_path`: local do SQLite;
- `storage.snapshot_path`: copia serializada da configuracao carregada.

## 14. Aderencia ao PRD e leitura critica da V1

### 14.1 Requisitos claramente atendidos

Atendidos pela implementacao atual:

- whitelist de servidores confiaveis;
- sondagem ativa DHCP com Scapy via DHCPDISCOVER;
- captura e extracao de metadados de DHCPOFFER;
- classificacao `trusted` / `suspect` / `anomaly`;
- geracao de evento estruturado para rogue DHCP;
- persistencia local de execucoes, respostas, eventos e snapshot de configuracao;
- execucao manual;
- execucao recorrente via watchdog interno;
- core containerizado em Docker;
- sensor nativo no host;
- comunicacao local simples por HTTP com fallback em spool;
- bootstrap unico por script.

### 14.2 Requisitos atendidos parcialmente ou com tradeoff

#### Dashboard web

O PRD listava dashboard completo como fora de escopo da V1, mas o projeto ja possui uma UI funcional. Isso e positivo para demonstracao e uso real, embora a UI ainda seja um dashboard operacional leve, nao uma plataforma analitica completa.

#### Resiliencia

Existe resiliencia basica via spool, mas sem politicas mais maduras de retry, aging, observabilidade de backlog ou recuperacao com garantias mais fortes.

#### Configurabilidade

A configuracao e centralizada e bem modelada, mas ainda depende de restart para recarga. Nao existe runtime reconfiguravel.

### 14.3 Lacunas tecnicas reais da V1

- ausencia de autenticacao local entre componentes;
- ausencia de migracoes formais de banco;
- ausencia de uso real de `retries` no scanner;
- ausencia de controle de acesso ou endurecimento do endpoint do sensor;
- ausencia de testes end-to-end com rede real;
- ausencia de mecanismo nativo de restart de servicos pela UI;
- acoplamento relativamente alto entre backend e frontend estatico;
- `run-scan.sh` ainda carrega o legado do modo `fixture` como default.

## 15. Riscos, limitacoes e tradeoffs

### 15.1 Dependencia do host e privilegios

Este e o principal tradeoff do produto.

- vantagem: acesso real a DHCP no ambiente local;
- custo: sensor sensivel a permissao, interface e SO.

### 15.2 Sensibilidade da whitelist

Uma whitelist ruim torna a classificacao ruim. Este projeto acerta ao explicitar essa dependencia em vez de mascarar o problema com heuristica opaca.

### 15.3 Scheduler embutido

O `watchdog` interno simplifica a operacao, mas cria estado em memoria dentro do processo do sensor.

Consequencias:

- restart do processo zera estado do scheduler;
- nao ha historico persistido do watchdog alem dos scans produzidos;
- nao ha coordenacao externa para evitar multiplas instancias se o operador iniciar mais de um sensor fora do fluxo previsto.

### 15.4 SQLite como persistencia unica

Para a V1 e uma boa decisao.

Limites naturais:

- concorrencia limitada;
- ausencia de mecanismos analiticos mais sofisticados;
- manutencao manual de schema ao evoluir o produto.

### 15.5 Frontend sem build

Beneficios:

- simplicidade;
- deploy direto;
- pouca infraestrutura.

Custos:

- menor escalabilidade do frontend;
- i18n e estado mantidos manualmente;
- maior risco de regressao sem toolchain mais forte.

## 16. Recomendacoes de evolucao

### 16.1 Curto prazo

- implementar uso real de `retries` no scanner;
- adicionar endpoint ou servico de controle local para restart coordenado de core e sensor;
- endurecer exposicao local com politica mais restrita de CORS e, se necessario, token local;
- adicionar testes para spool e falhas de transporte;
- tornar `run-scan.sh` coerente com o modelo operacional atual.

### 16.2 Medio prazo

- introduzir versionamento de schema SQLite;
- persistir historico do watchdog e estatisticas de backlog do spool;
- melhorar logs do sensor com correlacao por `transaction_id` e posterior `run_id`;
- adicionar exportacao de eventos para SIEM/syslog/webhook;
- permitir reload controlado de `detector.yml` sem rebuild.

### 16.3 Longo prazo

- suportar multiplos sensores/sites;
- incorporar mecanismos de autenticacao entre sensores e core;
- adicionar deteccao passiva complementar a sondagem ativa;
- evoluir a UI para historico analitico e comparacoes temporais;
- suportar ambientes Linux como runtime primario adicional.

## 17. Conclusao tecnica

O projeto apresenta uma arquitetura tecnicamente coerente com o problema que pretende resolver. A decisao de separar `sensor` host-side e `core` containerizado nao e apenas uma concessao operacional: ela e a escolha correta para viabilizar Scapy no macOS sem comprometer a simplicidade de distribuicao do restante da aplicacao.

A V1 ja entrega um nucleo funcional completo:

- coleta ativa de respostas DHCP;
- classificacao contra lista de verdade;
- geracao de eventos rogue;
- persistencia auditavel;
- UI operacional local;
- modo recorrente via watchdog;
- bootstrap acessivel para uso real e demonstracao tecnica.

As principais fragilidades nao estao no desenho central, e sim nos limites esperados de uma primeira versao:

- seguranca local ainda minima;
- reconfiguracao dependente de restart;
- cobertura de testes ainda concentrada em logica de negocio e API, nao em runtime real de rede;
- backlog tecnico pequeno, mas visivel, em pontos como `retries`, script legado de `fixture` e schema sem migracoes.

Em sintese, o estado atual do `DHCP Sentinel` demonstra uma arquitetura enxuta, funcional e defensavel. O projeto esta bem posicionado como base de produto tecnico para evolucao futura e tambem como demonstracao de criterio arquitetural aplicado a um problema real de infraestrutura e seguranca de rede.

<div align="center">

```text
  ____   ____      _       ____   ____      _     ____    ___
 |  _ \ | __ )    / \     | __ ) |  _ \    / \   | __ )  / _ \
 | | | ||  _ \   / _ \    |  _ \ | |_) |  / _ \ |  _ \ | | | |
 | |_| || |_) | / ___ \   | |_) ||  _ <  / ___ \ | |_) || |_| |
 |____/ |____/ /_/   \_\  |____/ |_| \_\/_/   \_\|____/ \___/
```

# BRABO MYSQL CLUSTER

### MySQL InnoDB Cluster & ClusterSet Lab Automation for Windows

**Do ZIP ao ambiente de alta disponibilidade operacional, com Router, validação de roteamento e recuperação automatizada do laboratório.**

[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?style=for-the-badge&logo=powershell&logoColor=white)](brabo-innodb-cluster.ps1)
[![MySQL](https://img.shields.io/badge/MySQL-8.4%20LTS-4479A1?style=for-the-badge&logo=mysql&logoColor=white)](https://dev.mysql.com/doc/relnotes/mysql/8.4/en/)
[![Windows](https://img.shields.io/badge/Windows-x64-0078D4?style=for-the-badge&logo=windows&logoColor=white)](#requisitos)
[![AdminAPI](https://img.shields.io/badge/MySQL-AdminAPI-4479A1?style=for-the-badge)](https://dev.mysql.com/doc/mysql-shell/8.4/en/mysql-innodb-cluster.html)
[![DBA BRABO](https://img.shields.io/badge/Engineering-DBA%20BRABO-orange?style=for-the-badge)](https://dbabrabo.com.br)

**Automação • Alta disponibilidade • Disaster Recovery • Hands-on**

</div>

---

## O projeto

O **INNODB CLUSTER BRABO** é um script PowerShell para provisionar, operar, validar e remover laboratórios MySQL 8.4 LTS no Windows, utilizando os próprios componentes oficiais do ecossistema MySQL:

- MySQL Server
- MySQL Shell
- MySQL Router
- InnoDB Cluster
- InnoDB ClusterSet

O objetivo é transformar a preparação de um laboratório de alta disponibilidade em uma operação reproduzível, sem depender de Docker, WSL, instaladores MSI ou serviços Windows criados pelo instalador tradicional do MySQL.

Com um único arquivo `.ps1`, é possível criar um InnoDB Cluster de três membros ou evoluir esse ambiente para um InnoDB ClusterSet com dois clusters, testar a troca controlada do primário, simular a perda do site primário e executar o processo de recuperação do laboratório.

> **Não é apenas um instalador.** O script mantém estado, identifica o que já existe, executa as etapas necessárias e valida o funcionamento do ambiente através do MySQL Router.

## O que ele entrega

| Recurso | Implementação |
|---|---|
| Provisionamento | Download e extração dos ZIPs oficiais do MySQL Server, Shell e Router 8.4 |
| Instâncias | Sandboxes gerenciadas pelo MySQL Shell AdminAPI |
| Alta disponibilidade | InnoDB Cluster com três membros |
| Disaster Recovery | InnoDB ClusterSet com cluster primário e cluster réplica |
| Roteamento | MySQL Router com endpoints de leitura/escrita e somente leitura |
| Validação | Consultas reais através dos endpoints do Router |
| Replicação | Teste de propagação de uma linha do cluster primário para o réplica |
| Operação | Install, Start, Stop, Status, Switchover, Failover e Remove |
| Persistência | Estado do laboratório armazenado em `lab.json` |
| Diagnóstico | Transcript por execução e logs nativos dos componentes |
| Reexecução | Identificação de sandboxes já criadas, paradas ou em execução |

## Sumário

- [Arquitetura](#arquitetura)
- [Topologias disponíveis](#topologias-disponíveis)
- [Requisitos](#requisitos)
- [Instalação e início rápido](#instalação-e-início-rápido)
- [Ações disponíveis](#ações-disponíveis)
- [Parâmetros](#parâmetros)
- [Portas e endpoints](#portas-e-endpoints)
- [Como o script trabalha](#como-o-script-trabalha)
- [Validações e proteções](#validações-e-proteções)
- [Estrutura de diretórios](#estrutura-de-diretórios)
- [Exemplos operacionais](#exemplos-operacionais)
- [Logs e troubleshooting](#logs-e-troubleshooting)
- [Limitações e considerações](#limitações-e-considerações)
- [Segurança](#segurança)
- [Histórico](#histórico)
- [Referências oficiais](#referências-oficiais)

---

## Arquitetura

O script trabalha com dois modelos de laboratório. O primeiro utiliza um InnoDB Cluster com três instâncias locais. O segundo adiciona um segundo cluster e o administra por meio do InnoDB ClusterSet.

### Visão geral do fluxo

```mermaid
flowchart TD
    A([Execução do brabo-innodb-cluster.ps1]) --> B[Resolve Action e Topology]
    B --> C[Carrega lab.json]
    C --> D[Valida Windows, PowerShell, RAM, disco e portas]
    D --> E{Ação solicitada}
    E -->|Install| F[Download e extração dos ZIPs MySQL]
    E -->|Start| G[Localiza binários existentes]
    F --> H[Configura sandboxes]
    G --> H
    H --> I[Inicia ou reutiliza instâncias]
    I --> J[Configura InnoDB Cluster]
    J --> K{ClusterSet?}
    K -->|Sim| L[Configura ClusterSet e cluster réplica]
    K -->|Não| M[Configura MySQL Router]
    L --> N[Configura Routers]
    M --> N
    N --> O[Valida endpoints RW e RO]
    O --> P{ClusterSet e teste habilitado?}
    P -->|Sim| Q[Testa replicação entre clusters]
    P -->|Não| R[Resumo do laboratório]
    Q --> R
```

### Componentes utilizados

| Componente | Responsabilidade |
|---|---|
| `mysqld.exe` | Processo de banco de dados de cada sandbox |
| `mysqlsh.exe` | Execução das operações administrativas via AdminAPI |
| `mysqlrouter.exe` | Roteamento de conexões para os membros do cluster |
| `dba.deploySandboxInstance()` | Criação das instâncias locais |
| `dba.createCluster()` | Criação do InnoDB Cluster |
| `dba.getCluster()` | Acesso e administração do cluster |
| `createClusterSet()` | Criação do InnoDB ClusterSet |
| `createReplicaCluster()` | Criação do cluster réplica |
| `setPrimaryCluster()` | Switchover controlado |
| `forcePrimaryCluster()` | Promoção forçada no cenário de failover |
| `rejoinCluster()` | Reintegração do cluster ao ClusterSet |

---

## Topologias disponíveis

### 1. InnoDB Cluster

<badge color="success">Topologia padrão</badge>

Três instâncias MySQL locais formam um InnoDB Cluster com Group Replication em modo single-primary. O MySQL Router fornece os endpoints de escrita e leitura.

```mermaid
flowchart TB
    APP[Aplicação / MySQL Shell]
    subgraph LAB["Windows - INNODB CLUSTER BRABO"]
      R[MySQL Router]
      APP --> R
      R -->|RW :6446| N1
      R -->|RO :6447| N2
      subgraph IC["InnoDB Cluster - brabo_cluster"]
        N1["mysql sandbox :3310<br/>Primary"]
        N2["mysql sandbox :3320<br/>Secondary"]
        N3["mysql sandbox :3330<br/>Secondary"]
        N1 <-->|Group Replication| N2
        N2 <-->|Group Replication| N3
        N3 <-->|Group Replication| N1
      end
    end
```

| Elemento | Configuração padrão |
|---|---|
| Cluster | `brabo_cluster` |
| Membros | `3310`, `3320`, `3330` |
| Router | `brabo_router_a` |
| Endpoint RW | `127.0.0.1:6446` |
| Endpoint RO | `127.0.0.1:6447` |

### 2. InnoDB ClusterSet

<badge color="info">Alta disponibilidade + DR</badge>

A topologia ClusterSet utiliza dois InnoDB Clusters. O Site A é criado como primário por padrão e o Site B é configurado como cluster réplica. A replicação entre clusters é assíncrona e gerenciada pelo AdminAPI.

```mermaid
flowchart TB
    APP[Aplicação / MySQL Shell]
    subgraph SITEA["SITE A - brabo_cluster"]
      RA["MySQL Router A<br/>6446 RW | 6447 RO"]
      A1["3310 - Primary"]
      A2["3320 - Secondary"]
      A3["3330 - Secondary"]
      A1 <-->|Group Replication| A2
      A2 <-->|Group Replication| A3
      A3 <-->|Group Replication| A1
      RA --> A1
      RA --> A2
      RA --> A3
    end
    subgraph SITEB["SITE B - brabo_dr"]
      RB["MySQL Router B<br/>7446 RW | 7447 RO"]
      B1["3340 - Member"]
      B2["3350 - Member"]
      B3["3360 - Member"]
      B1 <-->|Group Replication| B2
      B2 <-->|Group Replication| B3
      B3 <-->|Group Replication| B1
      RB --> B1
      RB --> B2
      RB --> B3
    end
    APP --> RA
    APP --> RB
    SITEA ==>|"ClusterSet - replicação assíncrona"| SITEB
```

| Elemento | Site A | Site B |
|---|---|---|
| Cluster | `brabo_cluster` | `brabo_dr` |
| Membros | `3310`, `3320`, `3330` | `3340`, `3350`, `3360` |
| Router | `brabo_router_a` | `brabo_router_b` |
| RW | `6446` | `7446` |
| RO | `6447` | `7447` |

**Importante:** o ClusterSet não representa replicação síncrona entre sites. O Group Replication opera dentro de cada InnoDB Cluster; a replicação entre os clusters do ClusterSet é assíncrona.

---

## Requisitos

### Ambiente

| Requisito | Suporte / observação |
|---|---|
| Sistema operacional | Windows x64 |
| Windows Desktop | Windows 10 e Windows 11 |
| Windows Server | 2016, 2019, 2022 e 2025 x64 |
| PowerShell | 5.1 ou superior; PowerShell 7.x |
| MySQL | Linha 8.4 LTS |
| Rede | Acesso HTTPS aos endereços oficiais de download na primeira instalação |
| Disco | O script exige pelo menos 3 GB livres para uma instalação nova |
| Memória | Mínimo de 1 GB livre; o script estima o consumo das novas instâncias |
| Privilégio | Usuário comum, exceto quando for necessário instalar o Visual C++ Redistributable |

### Dependências

O script utiliza o **Microsoft Visual C++ Redistributable 2015–2022 x64**. A presença e a versão são verificadas antes de iniciar o laboratório.

Se o runtime estiver ausente ou antigo, será necessário executar o script como Administrador uma vez para instalar essa dependência, ou instalá-la manualmente:

[Microsoft Visual C++ Redistributable x64](https://aka.ms/vs/17/release/vc_redist.x64.exe)

### Restrições importantes

- O diretório definido em `-BaseDir` **não pode conter espaços**.
- As portas configuradas precisam estar disponíveis quando as instâncias forem criadas.
- O script usa `127.0.0.1` para os bind addresses das sandboxes e para o bind do Router.
- A primeira execução precisa acessar os servidores oficiais de download do MySQL.
- O script não instala o MySQL como serviço Windows.

---

## Instalação e início rápido

### 1. Obtenha o script

Baixe ou clone o repositório e abra um PowerShell no diretório do arquivo.

### 2. Libere a execução na sessão atual

```powershell
Set-ExecutionPolicy -Scope Process Bypass -Force
```

Essa alteração vale somente para o processo atual do PowerShell.

Se o Windows tiver marcado o arquivo como baixado da Internet:

```powershell
Unblock-File .\brabo-innodb-cluster.ps1
```

### 3. Criar um InnoDB Cluster

```powershell
.\brabo-innodb-cluster.ps1
```

Sem parâmetros, o script executa `Install` e cria a topologia `Cluster`.

### 4. Criar ou evoluir para InnoDB ClusterSet

```powershell
.\brabo-innodb-cluster.ps1 -Topology ClusterSet
```

Se já existir um laboratório `Cluster`, o script reaproveita o Site A e o transforma em ClusterSet, adicionando as instâncias do Site B. Não é necessário remover e recriar o primeiro cluster.

### 5. Verificar o laboratório

```powershell
.\brabo-innodb-cluster.ps1 -Action Status
```

### 6. Parar e iniciar

```powershell
# Para os Routers e as sandboxes, liberando memória
.\brabo-innodb-cluster.ps1 -Action Stop

# Inicia novamente as instâncias, clusters e Routers
.\brabo-innodb-cluster.ps1 -Action Start
```

---

## Ações disponíveis

O parâmetro `-Action` controla a operação executada.

| Ação | Descrição |
|---|---|
| `Install` | Valida pré-requisitos, instala/localiza os binários, cria ou inicia sandboxes, configura a topologia, inicializa Router e valida o ambiente |
| `Start` | Localiza os binários existentes, inicia sandboxes, recupera a topologia e os Routers, executa validações |
| `Stop` | Para os Routers e as sandboxes na ordem definida pelo script |
| `Status` | Exibe portas, processos, memória e status administrativo do Cluster ou ClusterSet |
| `Switchover` | Executa a troca controlada do cluster primário no ClusterSet |
| `Failover` | Simula a perda do cluster primário e promove o outro cluster com `forcePrimaryCluster()` |
| `Remove` | Remove sandboxes, diretórios dos Routers, estado e arquivos temporários do laboratório |
| `Remove -Purge` | Executa a remoção e também apaga o diretório-base, incluindo binários, downloads e logs |

### Ciclo operacional

```powershell
# Instalação inicial
.\brabo-innodb-cluster.ps1

# Consulta de status
.\brabo-innodb-cluster.ps1 -Action Status

# Parada
.\brabo-innodb-cluster.ps1 -Action Stop

# Inicialização / recuperação
.\brabo-innodb-cluster.ps1 -Action Start

# Remoção do laboratório, mantendo binários e downloads
.\brabo-innodb-cluster.ps1 -Action Remove

# Remoção completa
.\brabo-innodb-cluster.ps1 -Action Remove -Purge
```

`Switchover` e `Failover` são ações exclusivas da topologia `ClusterSet`.

---

## Parâmetros

### Parâmetros gerais

| Parâmetro | Padrão | Descrição |
|---|---|---|
| `-Action` | `Install` | `Install`, `Start`, `Stop`, `Status`, `Switchover`, `Failover` ou `Remove` |
| `-Topology` | Automático | `Cluster` ou `ClusterSet` |
| `-BaseDir` | `C:\DBABRABO\innodb-cluster` | Diretório-base do laboratório. Não pode conter espaços |
| `-Version` | Automática | Versão específica da linha 8.4. Exemplo: `8.4.13` |
| `-RootPassword` | `Brabo2026Lab` | Senha usada nas sandboxes; de 8 a 32 caracteres, limitada a letras, números, `_`, `.` e `-` |
| `-Force` | Desligado | Suprime confirmações interativas previstas pelo script |
| `-Purge` | Desligado | Com `-Action Remove`, remove também os binários, downloads e logs |

### Parâmetros de cluster

| Parâmetro | Padrão | Descrição |
|---|---|---|
| `-ClusterName` | `brabo_cluster` | Nome do InnoDB Cluster principal |
| `-DrClusterName` | `brabo_dr` | Nome do cluster réplica no ClusterSet |
| `-ClusterSetName` | `brabo_cs` | Nome do InnoDB ClusterSet |
| `-Ports` | `3310,3320,3330` | Portas das três instâncias do Site A |
| `-DrPorts` | `3340,3350,3360` | Portas das três instâncias do Site B |

### Exemplos de customização

```powershell
# Definir versão específica
.\brabo-innodb-cluster.ps1 -Version 8.4.13

# Alterar o diretório-base
.\brabo-innodb-cluster.ps1 -BaseDir C:\DBABRABO\mysql-lab

# Criar ClusterSet com nomes customizados
.\brabo-innodb-cluster.ps1 `
  -Topology ClusterSet `
  -ClusterName producao_lab `
  -DrClusterName dr_lab `
  -ClusterSetName brabo_cs_lab

# Definir portas customizadas
.\brabo-innodb-cluster.ps1 `
  -Topology ClusterSet `
  -Ports 4310,4320,4330 `
  -DrPorts 4340,4350,4360

# Definir senha para as sandboxes
.\brabo-innodb-cluster.ps1 -RootPassword MinhaSenha_Lab2026
```

> **Atenção ao tipo `[int[]]`:** passe `-Ports` e `-DrPorts` diretamente de dentro de uma sessão PowerShell. A passagem dessas listas por `powershell.exe -File` pode não converter os valores para o array de inteiros esperado pelo script.

### Comportamento de `-Topology`

- Em `Install`, se `-Topology` não for informado, o script reutiliza a topologia salva em `lab.json`; se não houver estado, cria `Cluster`.
- Em ações diferentes de `Install`, a topologia instalada é lida do estado. Um `-Topology` divergente é ignorado com aviso.
- Um laboratório `Cluster` pode evoluir para `ClusterSet` sem recriar o Site A.
- Um laboratório `ClusterSet` não pode ser convertido diretamente para `Cluster`; remova o laboratório e instale novamente.

---

## Portas e endpoints

### MySQL Server

| Instância | Topologia | Porta padrão |
|---|---|---:|
| Membro 1 | Cluster / Site A | `3310` |
| Membro 2 | Cluster / Site A | `3320` |
| Membro 3 | Cluster / Site A | `3330` |
| Membro 1 | ClusterSet / Site B | `3340` |
| Membro 2 | ClusterSet / Site B | `3350` |
| Membro 3 | ClusterSet / Site B | `3360` |

### MySQL Router

| Endpoint | Router A | Router B |
|---|---:|---:|
| Classic RW | `6446` | `7446` |
| Classic RO | `6447` | `7447` |
| X Protocol RW | `64460` | `74460` |
| X Protocol RO | `64470` | `74470` |
| RW split | `6450` | `7450` |

As portas do Router são extraídas do `mysqlrouter.conf` gerado no bootstrap. Os valores acima representam a configuração padrão do script.

### Bind e exposição de rede

O script configura os endereços de bind das sandboxes para `127.0.0.1` e utiliza `--conf-bind-address 127.0.0.1` no bootstrap do Router. O REST do Router é desabilitado com `--disable-rest`.

O laboratório foi pensado para execução local na máquina Windows, não para receber conexões de outras máquinas da rede.

---

## Como o script trabalha

### 1. Pré-validação

Antes de provisionar novas instâncias, o script verifica:

- Windows de 64 bits e versão mínima do PowerShell.
- Ausência de espaços no `BaseDir`.
- Formato e tamanho da senha.
- Quantidade mínima de portas e ausência de sobreposição entre os sites.
- Memória física disponível.
- Espaço livre em disco.
- Portas que já estejam em uso por outros processos.

Se a memória livre estiver abaixo de 1 GB, a execução é interrompida. Quando a criação de instâncias puder deixar o Windows com pouca memória, o script apresenta um aviso e solicita confirmação, exceto quando `-Force` for utilizado.

### 2. Download e preparação dos binários

O script baixa os pacotes ZIP oficiais de:

- MySQL Server 8.4
- MySQL Shell 8.4
- MySQL Router 8.4

A detecção automática consulta as páginas oficiais e tenta as URLs de download e de arquivo histórico. Também é possível fixar uma versão por `-Version`.

Os arquivos são extraídos em `bin\`. O script verifica a assinatura básica do arquivo baixado e executa `--version` nos três binários antes de continuar.

**Não há instalação MSI nem criação de serviço Windows para os componentes MySQL.**

### 3. Sandboxes

As instâncias são criadas pelo MySQL Shell AdminAPI através de `dba.deploySandboxInstance()`.

Antes de agir, cada porta é classificada como:

- `deploy`: ainda não existe sandbox.
- `start`: sandbox existe, mas não está em execução.
- `running`: instância já está em execução.

Esse controle permite executar novamente o script sem recriar indiscriminadamente as instâncias.

### 4. Configuração de memória

O script aplica um conjunto de opções reduzidas para laboratório, incluindo:

```ini
bind_address=127.0.0.1
mysqlx_bind_address=127.0.0.1

innodb_buffer_pool_size=64M
innodb_log_buffer_size=8M
innodb_redo_log_capacity=64M

max_connections=60
table_open_cache=256
thread_cache_size=8
temptable_max_ram=32M
key_buffer_size=8M
binlog_expire_logs_seconds=86400

performance_schema_digests_size=1000
performance_schema_events_statements_history_long_size=1000
performance_schema_events_stages_history_long_size=1000
performance_schema_events_waits_history_long_size=1000
performance_schema_events_transactions_history_long_size=1000
```

A configuração é propositalmente enxuta para permitir que várias instâncias coexistam em uma estação de trabalho. Ao encontrar sandboxes existentes, o script acrescenta opções ausentes ao `my.cnf`, sem substituir as opções já encontradas.

### 5. InnoDB Cluster e ClusterSet

No modo `Cluster`, o script cria ou recupera o InnoDB Cluster principal e garante a presença dos membros configurados.

No modo `ClusterSet`, ele:

1. Configura o cluster primário.
2. Cria ou acessa o InnoDB ClusterSet.
3. Cria o cluster réplica usando `createReplicaCluster()`.
4. Tenta o método de recuperação incremental.
5. Se o método incremental falhar, tenta novamente usando clone.
6. Verifica a saúde do ClusterSet.
7. Tenta reintegrar clusters que estejam fora do estado esperado com `rejoinCluster()`.

### 6. MySQL Router

O Router é inicializado por bootstrap e executado em processo próprio, sem serviço Windows criado pelo script.

O arquivo `lab.json` registra o escopo de configuração do Router A. Quando a topologia muda de `Cluster` para `ClusterSet`, o script identifica a divergência e refaz o bootstrap do Router A para acompanhar a nova topologia.

Há também tratamento para versões do Router que não aceitam `--conf-base-port`: nesse caso, o script executa o bootstrap padrão e ajusta as portas no arquivo de configuração.

### 7. Validação funcional

A validação não se limita a verificar se os processos estão ativos ou se as portas estão abertas.

O script conecta-se aos endpoints RW e RO do Router e executa:

```sql
SELECT @@port, @@super_read_only;
```

Assim, é possível verificar qual membro recebeu a conexão e o estado de leitura/escrita observado por aquela conexão.

No ClusterSet, o script também:

1. Cria o schema `brabo_lab`, se necessário.
2. Cria a tabela `brabo_lab.ping`, se necessário.
3. Insere uma marca única pelo endpoint RW.
4. Consulta o cluster réplica.
5. Aguarda a propagação por até 20 segundos.

Se a linha não chegar dentro desse intervalo, a validação falha.

---

## Validações e proteções

| Cenário | Comportamento implementado |
|---|---|
| Windows x86 | Interrompe a execução |
| PowerShell abaixo de 5.1 | Interrompe a execução |
| `BaseDir` com espaço | Interrompe com mensagem explicativa |
| Senha fora do padrão | Interrompe a execução |
| Menos de três portas | Interrompe a execução |
| Portas repetidas entre os sites | Interrompe a execução |
| Cluster e réplica com o mesmo nome | Interrompe a execução |
| Menos de 1 GB de RAM livre | Interrompe a execução |
| Pouco espaço em disco na instalação nova | Interrompe a execução |
| Porta necessária já ocupada | Interrompe e informa as portas |
| VC++ ausente ou antigo | Solicita instalação com privilégio administrativo |
| Binário não executa | Interrompe e orienta verificar o runtime |
| Sandbox já em execução | Reutiliza a instância |
| Sandbox existente e parada | Inicia a instância |
| Cluster em outage completo | Tenta `rebootClusterFromCompleteOutage()` |
| Cluster réplica fora do estado esperado | Tenta `rejoinCluster()` |
| Router com escopo antigo | Refaz o bootstrap quando necessário |
| Falha na validação RW/RO | Interrompe a etapa de validação |
| Replicação não observada em até 20 segundos | Interrompe a validação do ClusterSet |

### Proteção de senha em logs

As rotinas de execução dos binários substituem o valor de `RootPassword` por `********` antes de imprimir as linhas capturadas.

Isso reduz a exposição acidental da senha nos transcripts e nas saídas dessas rotinas. Ainda assim, utilize uma senha exclusiva para o laboratório e não publique logs sem revisá-los.

---

## Exemplos operacionais

### Criar o Cluster padrão

```powershell
.\brabo-innodb-cluster.ps1
```

Resultado esperado em alto nível:

```text
>>> Checando pre-requisitos (topologia: Cluster)
    [OK] Windows x64, PowerShell 7.x
    [OK] RAM livre
    [OK] Disco livre
    [OK] Portas livres

>>> Binarios MySQL 8.4 LTS (Server / Shell / Router)
    [OK] MySQL Server
    [OK] MySQL Shell
    [OK] MySQL Router

>>> Instancias sandbox (3310, 3320, 3330)
    [OK] 3 instancias no ar

>>> InnoDB Cluster 'brabo_cluster'
    [OK] Cluster 'brabo_cluster' configurado

>>> MySQL Router
    [OK] brabo_router_a rodando

>>> Validando roteamento pelo(s) Router(s)
    >> brabo_router_a RW -> membro 3310
    >> brabo_router_a RO -> membro 3320
    [OK] Roteamento RW/RO funcionando
```

### Evoluir para ClusterSet

```powershell
.\brabo-innodb-cluster.ps1 -Topology ClusterSet
```

O Site A existente é reutilizado. O script cria as três sandboxes adicionais do Site B, configura o ClusterSet e realiza o bootstrap do segundo Router.

### Executar Switchover

```powershell
.\brabo-innodb-cluster.ps1 -Action Switchover
```

A operação utiliza:

```javascript
cs.setPrimaryCluster(target);
```

O script atualiza o `PrimaryCluster` no `lab.json`, aguarda alguns segundos e executa novamente a validação do Router e da replicação.

O Router acompanha a mudança do primário através dos metadados do ClusterSet.

### Simular Failover

```powershell
.\brabo-innodb-cluster.ps1 -Action Failover
```

O script solicita confirmação explícita, a menos que `-Force` seja utilizado.

A operação:

1. Identifica o cluster primário atual.
2. Finaliza as três sandboxes desse cluster.
3. Executa `forcePrimaryCluster()` no cluster alternativo.
4. Atualiza o estado persistido.
5. Valida os endpoints RW e RO.

O teste de replicação entre clusters é ignorado nessa etapa porque o site antigo foi derrubado e fica `INVALIDATED`.

Para iniciar novamente o laboratório e tentar reintegrar o site anterior:

```powershell
.\brabo-innodb-cluster.ps1 -Action Start
```

### Remover o laboratório

```powershell
# Remove sandboxes, Routers e estado.
# Mantém binários, downloads e logs.
.\brabo-innodb-cluster.ps1 -Action Remove

# Remove o conteúdo do diretório-base.
.\brabo-innodb-cluster.ps1 -Action Remove -Purge
```

> `Remove -Purge` é destrutivo para o conteúdo de `BaseDir`. Confira o caminho antes de executar. A operação também remove do PATH do usuário a entrada de diretório do MySQL Shell adicionada pelo script.

---

## Estrutura de diretórios

Com o `BaseDir` padrão, a estrutura de trabalho é:

```text
C:\DBABRABO\innodb-cluster
│
├── bin\
│   ├── mysql-8.4.x-winx64\
│   ├── mysql-shell-8.4.x-windows-x86-64bit\
│   └── mysql-router-8.4.x-winx64\
│
├── downloads\
│   └── Pacotes ZIP e dependências baixadas
│
├── sandboxes\
│   ├── 3310\
│   ├── 3320\
│   ├── 3330\
│   ├── 3340\
│   ├── 3350\
│   └── 3360\
│
├── router_a\
│   ├── mysqlrouter.conf
│   └── log\
│
├── router_b\
│   ├── mysqlrouter.conf
│   └── log\
│
├── logs\
│   └── install-YYYYMMDD-HHMMSS.log
│
├── tmp\
└── lab.json
```

No modo `Cluster`, o script utiliza somente as três sandboxes do Site A e o Router A. O diretório do Site B é utilizado no modo `ClusterSet`.

### Estado persistido: `lab.json`

O arquivo registra informações essenciais para as próximas operações:

```json
{
  "Topology": "ClusterSet",
  "PrimaryCluster": "brabo_cluster",
  "RouterAScope": "ClusterSet"
}
```

O estado permite executar `Start`, `Stop` e `Status` sem informar novamente a topologia. O campo `PrimaryCluster` é atualizado durante Switchover e Failover.

---

## Logs e troubleshooting

### Logs de execução

Cada execução tenta gerar um transcript em:

```text
<BaseDir>\logs\<action>-<yyyyMMdd-HHmmss>.log
```

Exemplos:

```text
C:\DBABRABO\innodb-cluster\logs\install-20261126-203000.log
C:\DBABRABO\innodb-cluster\logs\status-20261126-204000.log
C:\DBABRABO\innodb-cluster\logs\failover-20261126-205000.log
```

### Logs nativos

| Componente | Local |
|---|---|
| MySQL Router A | `router_a\log\mysqlrouter.log` |
| MySQL Router B | `router_b\log\mysqlrouter.log` |
| Sandbox | `sandboxes\<porta>\sandboxdata\error.log` |
| Estado | `lab.json` |
| Transcript | `logs\<action>-<timestamp>.log` |

### Códigos de saída

| Código | Significado |
|---:|---|
| `0` | Ação concluída |
| `1` | Erro durante a execução |

O script imprime o caminho do transcript ao capturar uma falha e encerra com código `1`. A próxima execução pode continuar a partir do estado e dos recursos que permaneceram no diretório do laboratório.

### Problemas comuns

**1. `BaseDir` contém espaços**

Utilize um caminho como:

```powershell
-BaseDir C:\DBABRABO\innodb-cluster
```

Evite caminhos como `C:\Users\Nome Sobrenome\...`.

**2. Visual C++ Redistributable ausente**

Instale o runtime x64 2015–2022. Se optar pela instalação automática, execute o script como Administrador somente para essa etapa.

**3. Porta já está em uso**

Verifique o processo que está escutando:

```powershell
Get-NetTCPConnection -State Listen |
    Sort-Object LocalPort |
    Format-Table LocalAddress, LocalPort, OwningProcess
```

Ou altere `-Ports` e `-DrPorts`.

**4. Instâncias não iniciam**

Consulte o log da sandbox correspondente:

```text
C:\DBABRABO\innodb-cluster\sandboxes\<porta>\sandboxdata\error.log
```

**5. Router não abre o endpoint**

Consulte:

```text
C:\DBABRABO\innodb-cluster\router_a\log\mysqlrouter.log
C:\DBABRABO\innodb-cluster\router_b\log\mysqlrouter.log
```

**6. ClusterSet não volta a replicar após uma interrupção**

Execute:

```powershell
.\brabo-innodb-cluster.ps1 -Action Start
```

O fluxo de inicialização verifica o estado do ClusterSet e tenta executar `rejoinCluster()` nos clusters que precisam ser reintegrados.

---

## Limitações e considerações

Este projeto foi desenhado para laboratório local e treinamento técnico.

- Não é um instalador de ambiente de produção.
- As instâncias são sandboxes locais e usam configurações reduzidas de memória.
- A replicação do ClusterSet entre os sites é assíncrona.
- O teste de propagação verifica uma linha de laboratório, não mede RPO/RTO de produção.
- `Failover` encerra deliberadamente os processos das três instâncias do cluster primário atual.
- O comportamento de recuperação depende do estado dos metadados, da disponibilidade dos membros e das condições do ClusterSet.
- O script não configura TLS, firewall para acesso remoto, monitoramento externo, backup de produção ou hardening de servidores.
- A configuração de bind em loopback impede que este laboratório seja tratado como cluster distribuído entre hosts.

## Segurança

**Use este projeto somente em ambientes de laboratório controlados.**

1. Altere `-RootPassword` para uma senha exclusiva.
2. Não exponha as portas do laboratório à rede.
3. Não reutilize as configurações de memória das sandboxes em produção.
4. Não execute `Failover` em ambientes que contenham dados ou serviços importantes.
5. Revise os logs antes de compartilhá-los.
6. Confira o `BaseDir` antes de utilizar `Remove -Purge`.

A senha padrão existe para facilitar a inicialização didática. Ela não deve ser mantida em ambientes compartilhados.

---

## Histórico

| Versão | Alterações |
|---|---|
| **v2** | Suporte a InnoDB ClusterSet, Switchover, Failover, recuperação com `rejoinCluster()`, persistência do cluster primário e do escopo do Router, ajuste de memória, logs por execução e remoção completa com `-Purge`. |
| **v1** | Implementação inicial de InnoDB Cluster com três sandboxes e um MySQL Router. |

---

## Referências oficiais

- [MySQL 8.4 Reference Manual](https://dev.mysql.com/doc/refman/8.4/en/)
- [MySQL Shell 8.4](https://dev.mysql.com/doc/mysql-shell/8.4/en/)
- [AdminAPI - InnoDB Cluster](https://dev.mysql.com/doc/mysql-shell/8.4/en/mysql-innodb-cluster.html)
- [InnoDB ClusterSet](https://dev.mysql.com/doc/mysql-shell/8.4/en/innodb-clusterset.html)
- [MySQL Router 8.4](https://dev.mysql.com/doc/mysql-router/8.4/en/)
- [MySQL Downloads - Server 8.4](https://dev.mysql.com/downloads/mysql/8.4.html)
- [MySQL Shell Downloads](https://dev.mysql.com/downloads/shell/)
- [MySQL Router Downloads](https://dev.mysql.com/downloads/router/)

---

<div align="center">

**Desenvolvido por DBA BRABO**

[dbabrabo.com.br](https://dbabrabo.com.br) · [LinkedIn](https://www.linkedin.com/company/dbabrabo/) · [Instagram](https://www.instagram.com/dbabrabo/)

*Automação de laboratório. Engenharia de banco de dados. Conhecimento na prática.*

</div>

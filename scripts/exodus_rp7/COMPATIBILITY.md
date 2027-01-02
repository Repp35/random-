# Comparação com o dump 7242

Base do repositório: `1b61ff2dbade4e4f4430a29df81c6a80960f872c`.
Artefato fornecido: `SrcDump_12979690461_1798591003.zip`.
SHA-256: `f6062c635763955720b911187093bf07498f1691fb6d37179e0397c6cb018098`.
O `game_info.txt` identifica place `12979690461`, versão `7242`, game `4538598064`.
O resumo informa 1133 scripts decompilados e 81 falhas. Código exclusivo do
servidor não está disponível nesse artefato. A comparação é estática e não
certifica execução no jogo nem aceitação final de entradas no servidor.

## Constatações

Os números abaixo referem-se aos índices de scripts do dump.

| Área | Evidência | Resultado |
| --- | --- | --- |
| Intervalo de entrada | 0862, `Deflect`: 8 ms antes de atualizar `LastDeflectCallAt` | AP e Automático passam a usar esse intervalo; removida a associação com os 30 ms de `ParryConfig.ClickDebounce`. |
| Capacidade | 0862, `ClickInstance.Time = 1`; `OnClientTick` decrementa e remove expirados; `CPS_LIMIT` com padrão 50 | Automático consulta a fila real. Fila cheia impede chamada; não altera a fila nativa. |
| Excesso de entradas | 0862, `Deflect` com fila cheia chama `SendPress(0)` e aplica cooldown | Automático evita esse caminho e distribui o orçamento ao longo do segundo. |
| Métodos | 0862, `OnClientCreate`: ambos os botões e `TouchTap` chamam `Deflect` | Button, Nativo e Nativo otimizado compartilham o limite final. A disponibilidade real do callback ainda depende do ambiente. |
| Interface | 0853, `StandardAbilityInterface`; 0164, `TrainingAreaClient` | Corrigido o caminho principal para `Interface/HUD/Bottom/Abilities/Deflect/Button`; priorizadas as referências `UIAbilityButton` e `MobileUIAbilityButton` da habilidade. |
| IDs de habilidades | 0901, `AbilityID` | Conferidos Deflect=1, Dash=2, FierceDeflect=19, DarkSeal=20 e SpatialAwareness=28. |
| Partida | 0904, `MatchStatus` | `InGame=6` confere. |
| Bola | 0785, `GameInfo.Init` | `GameBall` no workspace do cliente confere. |
| Replicação | 0925, `BallReplicator.Decode` | Buffer mínimo de 96 bytes, sequência u16 e campos utilizados pelo RP7 conferem. O buffer não fornece flightId; a associação com atributos continua sendo validada no cliente. |
| Janela e raio | 0862, `estimateWindow`, `isCloseRally`, `GetParryRange` | Fórmula 0,85→0,2 s, pressão de clash, raio base 8,5 e crescimento até 16 conferem. A janela adicional de jogador iniciante existe no servidor; o RP7 mantém uma estimativa conservadora sem presumir esse bônus. |
| Clash | 0821, `GameBall.IsInClash` | Distância de 35 studs, validade de 1 s e extensão até 2,5 s com o mesmo alvo conferem. |
| Dash e Dark | 0861 e 0860 | Dash de 120 studs/s durante 0,2 s no cliente; evento de Dark e estado `DarkSealed` conferem. |
| Eventos observados | 0242/0869, 0862, 0240/0844 | Conferidos IDs de Manifest, Parry e Hit utilizados em `telemetry.luau`. |
| Roletas | 0254, `CrateCode` | Os três identificadores de consulta/abertura utilizados em `features.luau` estão presentes no dump. |

## Distribuição automática

Somente o modo de taxa **Automático** recebe o novo controle de cadência.
A taxa alvo é `min(1 / nativeClickGap, capacidade)`. O spam manual em taxa
Automático usa toda a capacidade; o recurso Auto Spam preserva sua reserva de
uma vaga para o AP. CPS, CPF e MS mantêm as quantidades e a compensação de frames
selecionadas. O método Nativo otimizado conserva suas verificações anteriores.
Nenhum caminho modifica timestamps, cooldowns, capacidade ou sequência do jogo.

O Automático usa um timer pendente, revalida habilidade/método/modo antes da
chamada e confirma admissão pela mudança na fila local. Trocas de habilidade,
método, proprietário do spam ou encerramento invalidam trabalho pendente.
`AutoParryLabStats()` expõe `automaticTargetCps` e `automaticNextAt`.
`AutoParryLabDiagnostics()` expõe a versão do artefato e a versão em execução,
permitindo identificar quando a evidência deixou de corresponder ao jogo.

## Verificação isolada

```sh
python3 scripts/exodus_rp7/build_dist.py
python3 tests/run_exodus_rp7.py
```

Na simulação de 10 s a 60 FPS, com capacidade 50 e as regras de admissão acima,
cada método obteve 480 admissões locais, comparadas a 300 no modelo anterior
com gate de 30 ms, e zero defesas falsas no Automático. Não é um benchmark
feito dentro do Roblox. Os timers reais dependem do agendador e do FPS.
Os testes também cobrem limite zero, mudança do limite em execução, reserva
para AP, troca de método/habilidade/modo, interrupção e preservação de CPF.

A confirmação seguinte exige executar no place/version compatível, observar
`nativeFakePresses`, as entradas locais e eventos de parry separadamente, e
registrar uma sessão com `RecordMatchData`. Uma chamada local não equivale
a parry aceito pelo servidor. Não há informação suficiente para garantir todas
as validações de servidor ou todas as funcionalidades nas 81 fontes ausentes.

## Reações 10.3.3

`reactions.luau` separa o nascimento da bola da habilidade FreezeAbility.
Em 0844, `MoveBall` chama `CheckDeadOrParry` também durante `WaitBeforeMove`;
por isso a posição parada pode ser preservada para preparar a reação. Porém,
sem prazo de liberação replicado, `locked` continua impedindo o disparo para
não gastar a janela cedo. Não há expansão de raio enquanto ela está parada.
O primeiro pacote válido sem lock rearma o latch e dispara a avaliação imediata,
mantendo filtros de teleporte e sequência. Antecipar o nascimento por tempo
continua bloqueado: o cliente não conhece WaitBeforeMove com precisão.

FreezeAbility (0866/0844) marca `BallData.Frozen`, escolhe o próprio autor
como alvo e define uma espera de até 5 s no servidor. Ele pode rebater antes;
o timeout escolhe um alvo aleatório. Esse tempo não é um prazo replicado.
Não se programa um clique com base em cinco segundos medidos no cliente.
A antecipação para outro jogador exige BlockStart ainda ativo, mira atual
selecionando o jogador local, mesma jogada, pacote recente e bola no raio base.
A liberação confirmada pode ser reconciliada com a posição parada recente,
atributos de parry e nova jogada, sem aguardar outra posição. Eventos ambíguos,
antigos, sem autor correspondente ou com outro alvo continuam bloqueados.
A previsão é uma estimativa; a confirmação continua pertencendo ao servidor.

Dash: sinais IsDashing, CamCFrame e DarkSealed da dupla reavaliam a entrada;
PostSimulation também acompanha velocidades, evitando depender de outro pacote
da bola. O horizonte máximo de 0,2 s vem de DashAbility (0861). A aproximação
usa movimento relativo e viagem de ida/volta com aceleração e ganho por parry,
respeitando a confirmação de alvo, a mira e os gates atuais de clash. O AP
inclui a velocidade do jogador no fechamento da distância. O código não pode
observar o início de um dash remoto antes que algum sinal chegue ao cliente.

Testes adicionais: `tests/rp7_reactions.lua`, incluído no runner. Cobrem freeze
real separado de locked, bloqueio de previsão expirada/cancelada ou com mira
alterada, liberação confirmada antes do pacote de posição e aproximação em
ambas as perspectivas. Não houve execução no Roblox nesta revisão.

## Revisão da interface e antecipação no mesmo dump

- `0862` e `0821`: `estimateWindow` aplica `ApplyClashPressure`; a janela
  chega a 80 ms aos 15 s e a zero aos 22 s. A versão 10.3.6 contornou os
  cortes de AS por sobreposição; a 10.3.7 remove esse contorno e corrige a
  origem da janela em todos os critérios de AS. `Game.ballWindow` usa somente
  a velocidade da bola; `Game.deflectWindow` mantém a pressão da defesa.
  Marcadores completos recebidos continuam renovando o clash sem depender
  de uma nova posição da bola.
- `0783` e `0844`: seleção de alvo usa câmera recebida, distância e seletor
  do jogo. Câmera ausente não é fabricada. Os sinais de câmera e a validação
  entre entradas continuam cortando o lote assim que outra seleção é observada.
- `0862` e `0804`: `BlockStart` recente pode antecipar a entrada nativa do AP
  com raios sobrepostos; `BlockLoop` e `Parry` não são evidência de abertura.
- `0861`: o vetor de dash é multiplicado por 120 durante 0,2 s. O contra-dash
  agora exige evento/animação recente e uma direção quase vertical; a fórmula
  anterior aceitava até X=118, Y=2 como movimento para cima.
- `0853`: o indicador do Dynamic é anexado às referências reais dos dois
  botões da habilidade, sem substituir a habilidade ou seu transporte.

### Reprodução do defeito de janela

`tests/rp7_spam_window.lua` reproduz a fórmula de `0821` com `0862` e exercita
os dois cálculos de produção. A 600 studs/s e 18 s de clash, a janela nativa
é aproximadamente 45,7 ms: o fator de 0,7 deixava o prazo de AS em 32 ms.
Um dado de 40 ms ultrapassava esse prazo sem qualquer mudança de velocidade.
A janela baseada só na bola permanece em 200 ms (140 ms com o mesmo fator).
Não foi criado piso para a pressão nem removido um critério por proximidade.

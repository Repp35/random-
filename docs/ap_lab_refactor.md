# AP Lab: revisão do fluxo de alvo e parry

Referência original: `75ee99fd8f7bb10f705b17112606e704f890b63e`.
Referência do jogo: scripts cliente e módulos do arquivo `SrcDump_Bola_Fantasma_5.zip`.
A reconstrução de ServerScriptService do dump anterior não foi usada.

## Definições usadas

| Estado ou condição | Consequência |
| --- | --- |
| Cooldown reversível / confirmação pendente | Continua sendo permitido chamar o deflect nativo. Não cria miss e não bloqueia AP globalmente. |
| Gate de cooldown do AS | É uma condição de desativação do spam. Tem proteção inicial e por proximidade, e tolerância ajustada por velocidade. Essa proteção não anula os outros gates. |
| Janela nativa aberta | É acompanhada pelo `PendingPressAt`/`PendingPredictUntil` que o jogo criou. Cliques adicionais que apenas entram na fila não reiniciam esse relógio. |
| Janela terminada e defesa ainda indisponível | Depois da margem de confirmação, caracteriza o bloqueio da tentativa. Encerra o spam, impede cliques normais e permite avaliar o Fierce. |
| `BallMiss` | Confirmação adicional enviada pelo jogo, inclusive com indicação de caso não fatal. Não é a única forma de observar que a janela foi perdida. |
| Recuperação nativa / parry confirmado / novo personagem ou partida | Limpa o bloqueio correspondente. O gate de cooldown do AS não controla essa recuperação. |

O cooldown padrão de 1,45 s começa no clique; não se deve somar automaticamente 1,45 s ao fim da janela. A janela estimada comum varia de 850 a 200 ms. O código replicado do jogo também contém bônus de até 150 ms para certos jogadores e alterações de janela/cooldown em clash. A classificação da janela perdida considera essa margem, a ida e volta da confirmação e o processamento por frames.

## Mudanças no código

- `Game.deflect` é a entrada comum para AP, spam e Fierce. O AP exige alvo confirmado. O motor de spam chama o `Deflect` nativo durante a troca enquanto estiver ligado, inclusive durante cooldown; a função do jogo decide se aceita cada chamada.
- O AS tem estado binário. Não há estado `hold`, pausa do motor mantendo o mesmo clash nem transferência silenciosa de um clash antigo para terceiro alvo. Qualquer saída encerra essa ativação; o histórico válido permanece para uma ativação posterior.
- A ativação tem três gates independentes registrados em `AS.activationGates`: retorno do alvo quando a bola já estava a até 5 studs, troca recíproca confirmada (principal) e retorno previsto depois de um parry próprio confirmado. Todos recebem os mesmos argumentos e retornam uma proposta com parceiro, motivo e dados de contato; nenhum inicia, encerra ou bloqueia o motor. `AS:admit` aplica a validação comum de partida, alvo, voo, miss e parceiro. `AS:decide` só avalia ativação com o AS desligado e desativação com ele ligado.
- Todos os gates exigem a mesma proximidade atual entre os jogadores na admissão: `min(40, fullRadius * 1.1)`, com margem de 10% e teto absoluto de 40 studs. `fullRadius` continua sendo o alcance próprio, o alcance do adversário e a distância de morte nativa. A distância de 5 studs mede a bola e não substitui a distância ao adversário. As demais condições de cada gate permanecem válidas. `spamEntryDistance`, `spamEntryFullRadius`, `spamEntryPlayerReach` e `spamEntryGate` identificam a validação final.
- Desativar encerra o motor e limpa o estado dessa ativação, sem criar `rearm-delay`, `stopStamp`, `blocked` ou exigir um parry posterior à parada. Qualquer gate pode iniciar uma nova ativação, inclusive usando o histórico que ainda for válido. Essa é uma regra comum do ciclo de vida; nenhum gate tem uma exceção para reativar. Os gates de desativação são avaliados depois que existe uma ativação.
- A desativação tem uma lista central, `AS.deactivationGates`: validade do voo, fim do clash nativo, cooldown e janela de contato/retorno. Após a validação comum de personagem, vidas, partida, bola, miss e parceiro, todos recebem o mesmo snapshot de alcance e retornam um motivo ou nada. Basta um motivo para encerrar a ativação. O voo também é inválido se estiver possuído fora da graça nativa ou se a sincronização nativa contradisser o alvo/bloqueio. Pacotes aceitos e mudanças de bola congelada provocam reavaliação de saída.
- Act e deact mantêm a regra OR. O cooldown tem proteção inicial fixa de 150 ms dentro e fora do fullRadius; depois disso, o gate encerra fora do raio quando o cooldown contínuo ultrapassa o limiar original de 50 a 83,33 ms. O relógio do cooldown e a graça do mesmo parceiro sobrevivem a uma reativação enquanto o cooldown não terminar; nenhum ClashStartedAt reinicia esses relógios. A proteção não bloqueia outros gates. `lastSpamStop` conserva o motivo e contexto da última parada mesmo após outra ativação.
- O retorno a 5 studs é observado na troca real de alvo, inclusive se o motor anterior ainda estiver ligado naquele instante. Seu registro permanece disponível no mesmo retorno e sua validade inclui a margem de confirmação de ping/FPS; não é apagado ao parar ou iniciar o motor. Troca de alvo, personagem, bola, miss e reinício da partida invalidam o registro correspondente. Aproximar-se depois da troca não cria esse gate.
- O principal não depende mais de calcular déficit de CPS a partir de `ClickInstances.Time`: no dump esse campo é um contador regressivo de vida do clique, não um instante de clique. O fluxo ordenado de parries do jogo continua identificando a troca recíproca.
- O motor mantém 50 CPS nominais e chama `Deflect` nativo sem verificações adicionais de capacidade ou espaçamento do jogo. A admissão, os limites internos e a transmissão são responsabilidade da função nativa. O AP normal conserva suas verificações. Os gates de alvo, troca, janela e miss continuam sendo decisões de AP/AS. Não há envio direto de remotes pelo motor.
- O motor mantém prazos absolutos, sem antecipação e com piso de meio período entre tentativas. Descarta slots perdidos sem rajadas e não desloca a fase após cada atraso. `spamAttemptCps` mede tentativas; `spamMeasuredCps` mede pedidos nativos `SendPress(1)`, não confirmações do servidor. `spamLastCallGapMs` e `spamMaxCallGapMs` medem intervalos do motor; `spamLastNativeGapMs` e `spamMaxNativeGapMs` medem intervalos dos pedidos nativos observados. `spamTargetGapMs`, `spamSkippedSlots`, `spamMaxLatenessMs`, `spamGapOverTargetCount` e `spamRejectedAttempts` expõem desvios, perdas e tentativas sem admissão observada. A cadência não pode garantir intervalos exatos durante travamentos, limitação do scheduler ou rejeição nativa.
- O gate preventivo compara o contato/retorno previsto com o tempo restante da janela nativa. Encerra o spam antes de consumir cliques numa janela que já não alcançará o contato; isso ainda não é classificado como miss.
- Removidos tratamentos por nome de habilidade, incluindo Manifest, e pausas artificiais de imunidade/Calm/Fierce. Mudanças dessas habilidades são tratadas pelos dados reais de alvo, posição, direção, lock, grace e teleporte.
- Um clique anterior à entrada no alvo não pode reservar o voo novo como se ele já tivesse sido defendido. Isso evita herdar a espera de uma tentativa do ciclo anterior.
- Alvo não é inferido pela cor renderizada. O evento de alvo atualiza seu estado imediatamente e pede avaliação. O novo clique ainda exige snapshot coerente e válido.
- Nova habilidade de deflect recebe observação assim que é encontrada, sem aguardar a manutenção de módulos de 200 ms.
- O motor tem uma única oportunidade por `Heartbeat`, depois da fase de renderização em que o jogo atualiza os registros de clique. A avaliação por eventos pode ativar ou encerrar o spam, mas não dispara cliques. Os gates de saída são revalidados antes do envio. Não há mudanças no transporte ou nos limites nativos.
- Timing determinístico do AP: margem natural de 35 ms, bônus original baseado na velocidade da bola (até 100 ms), ping de ida e compensação de frame, limitados pela janela útil e pelo fator máximo original. Não há bônus adicional baseado na frequência ou pressão das trocas (ida e volta da bola). A trajetória, a janela nativa e o alcance por `DeflectRange` continuam inalterados. O último despacho confere se o contato cabe na janela já aberta.
- O AP normal (partida e treino) tem intervalo mínimo de 50 ms entre tentativas, considerando também o último clique nativo em partida. O despacho aguarda o prazo e reavalia o estado; há uma segunda checagem antes do envio. O spam mantém 50 CPS nominais e o resgate Fierce conserva sua lógica própria.
- Ping de ida entra na antecipação do envio. Ida e volta entram na confirmação da tentativa. A idade do snapshot é usada na reconstrução física, sem somar o ping novamente à posição.
- Uma queda de FPS passa a influenciar o frame utilizado imediatamente, sem esperar apenas a média suavizada. A compensação continua limitada pela janela nativa.
- Mantidas as previsões com jogador parado e em movimento, recuo, contato entre passos, curvas, quicadas, aceleração, bounds, posse e grace. Uma previsão pode atrasar o clique por movimento, não avançá-lo indevidamente.
- Previsões estacionárias compartilham o instante absoluto de contato. Um limite conservador de alcance evita integrar trajetórias que não podem alcançar o jogador no horizonte consultado.
- O treino usa tempo de contato, em vez de ignorar a janela e clicar imediatamente apenas porque a velocidade ultrapassou um valor fixo.
- O auto-update verifica novas versões a cada 15 segundos e pode aplicá-las durante a partida. A atualização conserva a compilação prévia, limpeza da instância anterior e recuperação em caso de falha.

## Observação da reação

`getgenv().AutoParryLabStats()` expõe `targetStateDelayMs`, `signalToEvaluationMs`, `inputDelayMs`, `lastPressGateReason`, `spamGateReason`, `missSource` e o custo da previsão. Reconhecer o alvo, aguardar a janela correta e enviar o clique são tempos separados.

Esta revisão foi feita pela leitura do fluxo e comparação com o dump, seguida de compilação de sintaxe. Não foi feita sessão dentro do Roblox nem novas execuções de suítes de testes após o pedido do usuário. Recuperação de FPS e latência real de reação precisam ser observadas no jogo. Um alvo alterado pelo servidor depois do envio do clique não pode ser previsto com certeza absoluta pelo cliente.

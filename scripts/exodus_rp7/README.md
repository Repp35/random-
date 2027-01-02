# Exodus RP7 remake

`loader.luau` carrega `dist.luau`. A distribuição contém o atualizador e as partes
em `modules/`, na ordem de `modules_order.txt`. Elas são unidades de fonte Luau
com escopo compartilhado, concatenadas pelo construtor; não são `require`s
independentes. `config.luau` contém os padrões compartilhados; os padrões de AP,
spam e entrada ficam nos respectivos componentes. `gameinfo.luau` reúne os dados
do jogo.

Gere e verifique a distribuição a partir da raiz do repositório:

```sh
python3 scripts/exodus_rp7/build_dist.py
python3 scripts/exodus_rp7/build_dist.py --check
texlua tests/exodus_rp7.lua
```

O fluxo do GitHub gera `dist.luau` em cada push. A atualização baixa uma
distribuição inteira de uma única revisão antes de substituir a sessão atual.
A mini permanece invisível ao iniciar sem configuração salva; sua visibilidade,
dimensões e posição podem ser salvas quando o executor fornece acesso a arquivos.
O estado ativo do spam manual não é salvo. Novas configurações começam em
**Nativo, CPF, 5 cliques por frame**. Isso equivale a 300 tentativas/s em
60 FPS; o intervalo nativo e `CPS_LIMIT` continuam limitando as entradas reais.
**Nativo otimizado** permanece disponível como alternativa. O Automático é separado.
O envio depende do FPS e das vagas na fila. A habilidade não é chamada antes
do intervalo nativo de 8 ms nem com a fila cheia, condição que no dump envia
uma entrada falsa e aplica cooldown.
Botão, teclado e toque passam pelo mesmo `Deflect`; trocar o transporte não
aumenta o limite. Entradas locais e defesas aceitas pelo servidor são medidas
diferentes. O método mantém os limites do jogo e os modos CPS, CPF, MS e
Automático continuam disponíveis.
O tema padrão é **Escuro**. A página **Configurações** oferece temas, perfis,
salvar/carregar, aparência e restaurar padrões. O perfil marcado para carregar
ao abrir tem prioridade; sem ele, carrega `settings`. Preferências salvas têm
prioridade sobre os padrões. A página **Mini UI** controla minis de AP, Auto
Spam e som da espada, sincronizadas com seus controles principais. A mini do
spam manual continua em sua seção original. Posições e ajustes são salvos.
**Combate → Áudio → Tirar som da espada** silencia os sons de espada do jogo.
Autor: **deltapolinha_2915**.
As abas usam ícones distintos para Combate, Mini UI, Configurações e Info.
O botão **Reiniciar** no rodapé prepara a distribuição atual antes de encerrar
a sessão e carregar a nova. Falha no download mantém a sessão em execução.
Em partida, a precisão limita a antecipação a uma fração de 0,4× da janela,
além do ping filtrado. O AP mede a aproximação entre posições do mesmo voo.
Pacotes e mudanças de alvo podem disparar a avaliação imediatamente. O Heartbeat
acompanha o movimento do jogador e o temporizador reavalia o intervalo de entrada.
No modo Button, o AP tenta a defesa nativa se nenhum botão disparar.
Para diagnosticar o tempo de resposta, consulte `AutoParryLabDiagnostics()`.
`packetToDecisionMs` mede da recepção local à decisão e `inputDelayMs` mede
da decisão ao retorno da entrada local. Nenhum mede a confirmação do servidor.

## Devoluções de perto

O módulo `returns.luau` usa o início de `BlockStart`, a distância e `CamCFrame`
para estimar o próximo alvo. `BlockLoop` e `Parry` não ativam essa estimativa. Quando os raios se tocam,
o AP também pode enviar a entrada nativa no `BlockStart`, antes da mudança
de alvo, se a bola já estiver perto e ambas as câmeras recebidas escolherem
a dupla. Esse caminho funciona mesmo com Auto Spam desligado e revalida
a evidência na entrada. A mesma abertura não envia duas entradas de AP.
Com ambas as miras voltadas para a dupla e uma devolução próxima dentro da
janela, o auto spam pode iniciar no Block, antes da confirmação da devolução.
Enquanto ela não chega, cada entrada revalida o mesmo Block, a distância e as
miras. Block cancelado, antigo ou com alvo diferente encerra essa abertura.
No modo Button, a estimativa também permite localizar os botões antecipadamente.

Quando o contato chega antes da próxima posição da bola, o AP compara o autor,
o horário e o alvo do parry com a jogada e o último pacote válido. Esse caminho
usa apenas o raio base e expira após 75 ms da recepção do contato. Se o pacote
chegar primeiro, o AP pode associá-lo à nova jogada assim que ela for confirmada.

Nos diagnósticos, `decisionSource` mostra a origem da última decisão.
`confirmedHits` e `reconciledBuffers` contam dados validados por cada caminho.
`predictionConfirmations` e `predictionRejections` comparam estimativas da câmera
com alvos confirmados. Esses contadores não medem defesas bem-sucedidas.

Em **Combate → Spam → Auto Spam**, ative com o AP ligado. O AP abre a defesa
na chegada. O spam usa o motor manual enquanto ambas as miras apontam para a dupla.
A janela de decisão vem de `Game.ballWindow`: depende apenas da velocidade
da bola (0,85→0,2 s entre a velocidade base e a máxima). Tempo de clash,
`ClashStartedAt` e pressão de clash não entram nesse cálculo. Os prazos de
retorno, a previsão de trajeto, a separação e o risco de dash usam essa mesma
janela; as verificações são executadas também com raios sobrepostos. Fila,
cooldown e a janela de cada defesa continuam sob controle da habilidade. Com raios separados,
exige uma devolução rápida da mesma dupla e tempo para ida e volta. Na saída,
a bola precisa estar nos dois raios. Depois de um corte, o spam aguarda
um novo parry do servidor. O ping não aumenta o tempo de autorização.
A última vaga da fila fica reservada ao AP. A mini manual tem prioridade.
O detector próprio de clash copia as regras de `IsInClash` do dump: participação
na última troca, distância de até 35 studs e validade de 1 segundo, estendida
até 2,5 segundos enquanto o alvo da bola coincide com o da última devolução.
Esse detector não chama o `IsInClash` nativo nem usa `ClashHits` como estado.
A renovação usa os marcadores completos já recebidos, sem aguardar outra
posição da bola para atualizar o horário do clash. Ao terminar, corta o auto spam. Cada corte, toggle desligado, reset da partida
ou encerramento da sessão limpa o histórico local; dados anteriores ao corte
não podem reativá-lo. A previsão por `BlockStart`, distância e mira é mantida.
A mira é reavaliada antes de cada entrada, nos sinais de câmera e após a
atualização da câmera em cada frame. Se o seletor do jogo escolher outro alvo
ou perder a dupla, a troca é cortada e o restante do lote é cancelado, mesmo
com a fila cheia ou sem novo pacote da bola. Mover a câmera mantendo o mesmo
alvo não corta a troca. A mira remota só pode ser avaliada quando seu
`CamCFrame` chega ao cliente.
Em `AutoParryLabStats()`, `reason` mostra a última decisão, `attempts` conta
tentativas locais e `requests` conta entradas observadas no cliente. Nenhum
desses contadores comprova aceitação no servidor.

## Organização e verificação

`modules_order.txt` é o manifesto de execução, com escopo compartilhado.
`gameinfo.luau` mantém a descoberta de módulos e o estado do jogo;
`cosmetics.luau` cuida de áudio e efeitos; `press_observer.luau` observa entradas.
`scheduler.luau` controla conexões, temporizadores, hooks e encerramento.
O construtor rejeita módulos ausentes, duplicados ou fora do manifesto.

Execute todas as verificações isoladas pela raiz:

```sh
python3 scripts/exodus_rp7/build_dist.py
python3 tests/run_exodus_rp7.py
```

O runner exige Python 3 e Lua 5.3+ ou `texlua`. A suíte principal também executa
os testes de interface. As demais cobrem habilidades, gravação, encerramento,
retornos do observador e erros do manifesto. Esses testes simulam Roblox;
não comprovam compatibilidade com uma versão do jogo em execução.

O spam preserva CPF, CPS e MS selecionados, incluindo a compensação após
frames demorados. Não há teto adicional de tentativas por lote. Somente a taxa
Automático usa `automatic_rate.luau`: calcula o orçamento a partir da fila real,
distribui as entradas e revalida o transporte antes de cada envio. Todos os
métodos passam pelo mesmo intervalo nativo de 8 ms no dump 7242. A fila do
jogo e seus cooldowns permanecem sob controle do jogo.

A comparação detalhada com o dump fornecido e as limitações da validação
estão em [COMPATIBILITY.md](COMPATIBILITY.md).

O gravador inicia desligado. Eventos próximos são agrupados em uma captura;
o histórico é congelado antes da escrita assíncrona. Há no máximo oito
capturas pendentes para conter uso de memória se os eventos se acumularem;
`recordingDropped` no estado interno de diagnóstico conta capturas excedentes.
Desativar a gravação ou encerrar a sessão invalida capturas pendentes e remove
as conexões do gravador. Falhas de disco são reportadas uma vez por sessão.

## Interface e dash — 10.3.6

A notificação usa título **Phantom Ball** e descrição **Exodus Hub**, em duas
linhas nativas da ExodusUI. O novo 100% das minis corresponde ao antigo 120%;
as escalas salvas passam a usar essa base. Dynamic Parry indica o modo e o
estado no próprio botão de block, recria o indicador quando o HUD muda e o
remove ao desativar ou encerrar a sessão.

O auto dash exige um sinal real (`IsDashing` ou animação Dash recente) junto
com movimento quase vertical: Y de 108 a 132 e componente horizontal de até
12 studs/s. Velocidade isolada, pulo e dash lateral não bastam. Cada dash
observado recebe no máximo uma resposta; o estado antigo não se renova sozinho.

## Correção de duração — 10.3.7

No dump 7242, `GameBall.ApplyClashPressure` leva a janela de uma defesa a
80 ms aos 15 s de clash e a zero aos 22 s. O AS reutilizava essa estimativa
como prazo da troca em `checkExchange`, `returnTimedOut`, `windowRisk`,
`separated` e `dashRisk`. Assim, a duração da troca apertava critérios do AS
mesmo sem mudar a bola. Agora esses cinco caminhos usam `Game.ballWindow`.
`Game.deflectWindow` conserva o cálculo de defesa com pressão para seus
outros consumidores. A exceção `Spam.overlapping` foi removida por completo.

Os testes cobrem três horas **simuladas** a 60 FPS em cada uma de duas
geometrias: raios sobrepostos e separados. Eles alternam alvos, variam a
velocidade e mantêm prazo de retorno, distância e risco de trajeto habilitados.
Também reproduzem as transições da fórmula do dump em 2, 15 e 22 s. Não são
horas dentro do Roblox nem prova de aceitação de entradas pelo servidor.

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
O estado ativo do spam manual não é salvo. O modo CPF padrão de 17 equivale
aproximadamente a 1000 CPS em 60 FPS; taxas reais dependem do executor, FPS e jogo.
Em partida, a precisão limita a antecipação a uma fração de 0,4× da janela,
além do ping filtrado. O AP mede a aproximação entre posições do mesmo voo.
Pacotes e mudanças de alvo podem disparar a avaliação imediatamente. O Heartbeat
acompanha o movimento do jogador e o temporizador reavalia o intervalo de entrada.
No modo Button, o AP tenta a defesa nativa se nenhum botão disparar.
Para diagnosticar o tempo de resposta, consulte `AutoParryLabDiagnostics()`.
`packetToDecisionMs` mede da recepção local à decisão e `inputDelayMs` mede
da decisão ao retorno da entrada local. Nenhum mede a confirmação do servidor.

## Devoluções de perto

O módulo `returns.luau` observa a animação de defesa do alvo próximo e usa
`CamCFrame` para estimar o próximo alvo. No modo Button, essa estimativa permite
localizar os botões antes da devolução. Só a confirmação do jogo libera a entrada.

Quando o contato chega antes da próxima posição da bola, o AP compara o autor,
o horário e o alvo do parry com a jogada e o último pacote válido. Esse caminho
usa apenas o raio base e expira após 75 ms da recepção do contato. Se o pacote
chegar primeiro, o AP pode associá-lo à nova jogada assim que ela for confirmada.

Nos diagnósticos, `decisionSource` mostra a origem da última decisão.
`confirmedHits` e `reconciledBuffers` contam dados validados por cada caminho.
`predictionConfirmations` e `predictionRejections` comparam estimativas da câmera
com alvos confirmados. Esses contadores não medem defesas bem-sucedidas.

Em **Combate → Spam → Auto Spam**, ative com o AP ligado. O AP abre a defesa
na chegada. O spam usa o motor manual enquanto a troca cabe nas janelas dos
dois jogadores e ambas as miras apontam para a dupla. Com raios separados,
exige uma devolução rápida da mesma dupla e tempo para ida e volta. Na saída,
a bola precisa estar nos dois raios. Depois de um corte, o spam aguarda
um novo parry do servidor. O ping não aumenta o tempo de autorização.
A última vaga da fila fica reservada ao AP. A mini manual tem prioridade.
Em `AutoParryLabStats()`, `reason` mostra a última decisão, `attempts` conta
tentativas locais e `requests` conta entradas observadas no cliente. Nenhum
desses contadores comprova aceitação no servidor.

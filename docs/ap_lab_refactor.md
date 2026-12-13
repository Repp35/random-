# AP Lab: revisão da refatoração

Referência: `ap_lab.luau` no commit `75ee99fd8f7bb10f705b17112606e704f890b63e`.
A primeira proposta curta foi descartada: substituía critérios importantes por aproximações.
A versão entregue parte do original e mantém suas decisões necessárias.

| Sistema | O que foi preservado |
| --- | --- |
| Voo e alvo | Épocas de entrada, saída e retorno, ordenação de pacotes, sequência com wrap, limite de idade, watermark após respawn e descarte de estado anterior ao último parry. |
| Física do AP | Curva, eixo, quicadas, bounds, grace antiga/nova, posse, aceleração, speed feel, contato contínuo entre passos e cache de reconstrução. |
| Timing do AP | Janela nativa e pressão de clash, antecipação por velocidade, ping e jitter, variação estável por voo, comparação entre jogador parado e em movimento, intenção de recuo e extrapolação vertical limitada. |
| Recuperação | Reserva por voo, confirmação de parry, cooldown direto e retido, pending prediction, predicted reset e rearmamento após expiração sem transformar timeout em miss confirmado. |
| Ativação do AS | Troca de alvo com bola a até 5 studs observada no instante da troca; caminho de troca recíproca confirmada; detecção de contato, déficit de cadência e grace do servidor; validade temporal, parceiro vivo e limites de distância. |
| Manutenção do spam | Distinção entre executar, aguardar e encerrar; grace inicial; transferência para terceiro alvo; janela de entrada/retorno; Manifest; congelamento; morte; troca de personagem; saída do jogador e fim de partida. |
| Habilidades | Pausas de imunidade e Calm, proteção após Manifest e confirmação nativa de parry. |
| Treino | TouchTap nativo, cooldown/lockout, ordenação e idade dos pacotes, spawn/despawn, troca de área e defesa imediata em velocidade alta. |
| Atualização | Fonte por SHA imutável, feed de commits, adiamento durante partida, rejeição de atualização que falha e tentativa de restaurar a fonte anterior. |

## Mudanças estruturais e correções

- `Game` concentra módulos, remotes, alvos, habilidades e `Game.deflect`. AP, spam e Fierce passam por essa entrada; ela chama as funções nativas sem alterar cooldown ou fabricar pacotes.
- `AP` concentra previsão, recuperação e despacho; `AS` decide admissão/manutenção; `Spam` controla estado e cadência; `Runtime` cuida do agendamento e limpeza.
- O motor de spam usa o mesmo Heartbeat do avaliador. Não abre outro loop nem repete a decisão completa de saída antes de cada clique do mesmo frame. O último gate de entrada continua dentro do deflect compartilhado.
- Métodos do motor ficam separados do estado apagável. O reset não pode apagar funções do próprio motor.
- Stop reutiliza a limpeza do motor, preservando o watermark que exige um novo parry antes de reativar.
- Cooldown usa campos nativos e eventos do servidor; foram retirados o caminho paralelo de observação da UI, espelhos e helpers sem uso no runtime.
- Removidas checagens de alvo/frescor já cobertas por `AP:targetConfirmed`, mantendo os critérios adicionais de recibo recíproco e watermark do AS.
- Fierce exige `BallMiss` não fatal recebido do servidor, dono vivo, mesma habilidade/personagem, voo sincronizado posterior e timing válido. Expiração local de previsão não autoriza Fierce. Cada recibo autoriza no máximo uma tentativa.
- O corte numérico do ponto mais próximo foi alinhado ao módulo vetorial do dump (`1e-8`).
- A confirmação visual de início usa uma notificação nativa em vez de manter uma GUI e um ciclo de tweens próprios.

## Validação

```sh
python3 tests/run_ap_lab.py --dump /caminho/Phantom --luau /caminho/luau
```

O runner compila o script, confere APIs do dump fornecido e executa o arquivo real com serviços e agendador controlados. Compara 500 trajetórias com o original, em duas formas de previsão, e outras 500 com a implementação nativa de simulação. Também testa ativação do AS, cadência, gates compartilhados, Fierce, treino, reservas, hooks e limpeza. Os testes não carregam a reconstrução do servidor.

O dump enviado antecede a atualização informada pelo usuário. Os resultados validam essa referência; a compatibilidade com o jogo atualizado depende de conferir o novo dump. Não foi feita uma sessão de teste dentro do Roblox.

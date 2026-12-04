# Modo Prova Web — Ubuntu / Navegador

Aplicação 100% web para avaliações em laboratório. Não exige instalação no computador do aluno.

## Histórico de notas: identificar a avaliação (03/12/2026)

O painel do professor exibe, na tabela **Histórico de notas**, a coluna **Avaliação** antes da data de finalização. O valor é o título armazenado no momento da conclusão, retornado pela RPC `teacher_dashboard` a partir de `grade_history.exam_title`, com `grade_history.exam_slug` como identificador estável. A exportação CSV contém as colunas **Avaliação** e **Identificador da avaliação**.

A consulta continua limitada à avaliação selecionada no painel; não é uma relação global de todas as provas. A implementação não altera valores, tentativas, resultados ou o histórico imutável. Se o professor alterar o nome de uma prova, registros antigos continuam associados ao título original.

Implementação: `migrations/033_identificacao_avaliacao_historico.sql`, `professor-shell.html`, `professor.js`. Testes: `tests/grade-history-exam-label-db.sql`, `tests/grade-history.test.cjs`, regressão do PostgreSQL no GitHub Actions.

---

## Ajustes pós-simulado e prova bimestral (01/12/2026)

- **Sala de espera:** os avatares e destinatários do chat exibem somente o primeiro nome dos estudantes, retornado pelo servidor para alunos presentes na mesma avaliação. Identificadores internos e histórico de notas não são divulgados aos colegas.
- **Liberação:** após a autorização individual do professor, o acompanhamento da sala abre automaticamente a tela de **regras**. A prova só começa quando o aluno confirma as regras e clica em **Iniciar avaliação**; o token da tentativa continua controlado pelo Supabase.
- **Fim e revisão:** após a finalização confirmada, o simulado apresenta a correção e o botão **Concluir revisão e voltar à sala de espera**. Na prova, aparece **Voltar à sala de espera**. A RPC `student_lobby_return` verifica se a tentativa foi finalizada antes de permitir o retorno. O chat permanece bloqueado durante a prova e pode voltar a funcionar no pátio após a finalização, conforme a configuração do professor. Uma tentativa concluída nunca é reaberta por esse retorno.
- **Escala de notas:** as novas correções usam `round((pontos obtidos/pontos possíveis) * 10, 2)`, com máximo 10. O painel, o resultado do simulado e as exportações mostram notas na escala **0 a 10**, convertendo visualmente resultados antigos sem alterar as notas brutas, a correção registrada ou o histórico imutável.
- **Prova bimestral de 03/12/2026:** 40 questões, sendo **28 fáceis, 10 médias e 2 difíceis**, dez questões por disciplina, com peso **0,25 ponto** cada. A classificação foi feita sobre as questões já existentes e não alterou seus enunciados ou gabaritos. A prova permanece fora do ar para publicação manual pelo professor.
- **Validação:** migrações `030_retorno_sala_nomes.sql`, `031_notas_escala_dez.sql`, `032_prova_bimestral_28_10_2.sql`; testes de fluxo `post-exam-flow.test.cjs`, de banco `post-exam-lobby-db.sql`, `grade-scale-ten-db.sql` e `bimestral-difficulty-db.sql`. As duas primeiras provas de integração foram também executadas em transação revertida no Supabase real. O histórico existente não foi recalculado.

---

## Ajustes pós-simulado (01/12/2026)

Após a aplicação do simulado de revisão, foram ajustados os fluxos abaixo:

- **Nomes no pátio:** os avatares e as menções do chat identificam colegas pelo **primeiro nome**, nunca pelo nome completo. A RPC de sala devolve apenas o primeiro nome mediante token válido.
- **Liberação automática das regras:** ao receber autorização, o aluno é conduzido diretamente da sala para **Regras da avaliação**, sem clicar em "Ir para prova". A autorização não inicia a contagem ou libera a prova antes de o aluno marcar que leu as regras e clicar em **Iniciar**. O login preserva essa transição mesmo se a autorização ocorrer durante a identificação.
- **Pós-prova:** na tela final do simulado o estudante pode conferir respostas e explicações. O botão **Concluir revisão e voltar à sala de espera** chama `student_lobby_return`. A RPC exige uma tentativa **finalizada** e mantém a tentativa fechada; alunos podem aguardar seus colegas no pátio sem reabrir questões. A sessão de retorno fica somente na aba do navegador, para recuperação após atualização.
- **Escala de notas:** todas as notas mostradas ao professor e aos alunos, inclusive exportações, são apresentadas de **0 a 10**. A função de correção `_grade_attempt` utiliza máximo 10 para *novas* finalizações. Registros históricos já finalizados **não são recalculados nem substituídos**; a interface converte a escala apenas para exibição.
- **Prova bimestral de 03/12:** as 40 questões existentes passam a **28 fáceis, 10 médias e 2 difíceis**, com **0,25 ponto por questão** (máximo **10**). Permanecem as questões e gabaritos previamente cadastrados. A revisão da classificação pelo professor deve ocorrer antes de publicar a prova.

SQL em `migrations/030_retorno_sala_nomes.sql`, `031_notas_escala_dez.sql` e `032_prova_bimestral_28_10_2.sql`. Testes em `tests/post-exam-lobby-db.sql`, `tests/grade-scale-ten-db.sql`, `tests/bimestral-difficulty-db.sql` e `tests/post-exam-flow.test.cjs`. Executar sempre os testes de regressão do workflow antes da aplicação oficial.

---

## Alunos: seleção de turma e vínculo excepcional (30/11/2026)

A página **Alunos** agora oferece seleção do estudante cadastrado (`studentEditSelect`) e escolha da **turma principal** em um menu (`studentAdminClass`) preenchido pela RPC `teacher_class_options`. O campo de turma não aceita mais digitação livre.

A opção **Permitir vínculo excepcional com outras turmas** abre caixas de seleção de turmas adicionais e exige confirmação explícita ao incluir ou remover vínculos. Destina-se principalmente aos alunos de teste; não é um vínculo automático nem duplica o cadastro. O mesmo `students.id` pode participar de provas de turmas distintas, com tentativas independentes por avaliação.

A migração `029_multiplas_turmas_alunos.sql` adiciona `student_class_memberships` com RLS habilitada, sem acesso direto para `anon` ou `authenticated`. A RPC `teacher_student_save_with_classes` valida o nome, as turmas existentes, a confirmação da exceção e situações com tentativas/presença ativas. A turma principal continua em `students.class_group`. Os alunos são reconhecidos também por seus vínculos adicionais em `student_lobby_join`, `student_lobby_enter`, liberação individual/coletiva, monitoramento e chat; a contagem de turmas considera os vínculos adicionais.

**Notas:** a finalização continua vinculada ao mesmo estudante e à avaliação correta. O histórico grava a turma da avaliação, e não necessariamente a turma principal do estudante. Nenhum cadastro ou nota anterior é migrado, duplicado ou apagado.

**Testes:** `tests/student-multi-class.test.cjs` valida os menus e a confirmação do professor. `tests/multi-class-students-db.sql` testa duas turmas, entrada e autorização, prevenção de vínculo sem confirmação, bloqueio de remoção durante tentativa, histórico de notas e remoção posterior, revertendo integralmente os dados fictícios por `ROLLBACK`. Ambos estão na suíte de CI.

---

## Correção do acesso à sala e restauração do painel (30/11/2026)

A navegação anterior encaminhava **Sala de espera** e **Painel de controle** de volta para `turmas.html` quando a URL não trazia um preset. Os links agora são atualizados no instante em que o professor seleciona a turma, e as páginas operacionais resolvem a avaliação em uso pelo Supabase quando são abertas sem parâmetros. URLs com turma e avaliação discordantes são corrigidas antes de carregar o monitoramento.

O `painel.html` reúne novamente **monitoramento e liberação individual/coletiva** (`monitoramento.js`), **tentativas e status**, **Continuar de onde parou**, **Nova tentativa (do zero)**, **ocorrências**, **notas e histórico**. Os botões de continuar/reiniciar só aparecem para um aluno **depois de existir uma tentativa**; quando não há tentativas, um aviso explica isso. A página `sala-espera.html` permanece dedicada ao monitoramento e ao chat supervisionado. A área `Turmas` continua sendo a referência para definir a avaliação em uso.

Revisões de cache `20261130-controle-integrado-1`. Regressão de navegação e de painéis em `tests/teacher-operational-navigation.test.cjs` e `tests/sala-espera-navigation.test.cjs`, mais a suíte integral de CI. As regras do Supabase e o histórico de notas não foram alterados nesta correção.

**Teste manual recomendado:** entrar em `turmas.html`, selecionar TESTE, abrir o Painel de controle, conferir os três estudantes, abrir Sala de espera e conferir o chat. Somente depois que o aluno iniciar uma tentativa será exibida a ação de reinício/continuação na tabela de tentativas.

## Fluxo atual: gestão por turma (30/11/2026)

**Esta seção substitui as instruções históricas de ingresso por código, avaliação padrão e botão "Vincular turma à avaliação" que ainda aparecem no histórico do README.** Os arquivos de código atuais ficam na raiz do repositório.

- **Professor:** `professor.html` autentica e encaminha para `turmas.html`; escolha entre **1º INF - B** e **TESTE**, selecione a avaliação em uso e salve. A própria turma oferece links para **Sala de espera**, **Resultados**, **Questões** e o link fixo do estudante.
- **Aluno:** a raiz `index.html` encaminha para `escolher-turma.html`. O aluno escolhe sua turma; o link permanente `turma.html?turma=<nome da turma>` consulta qual avaliação está em uso e encaminha para a identificação pelo nome completo. Não é necessário informar nem conhecer o slug do preset.
- **Sala de espera:** `sala-espera.html?exame=<slug>&turma=<turma>` mostra apenas a turma da avaliação vinculada, sem a antiga configuração manual de vínculo; liberações, chat, pedidos de ajuda e monitoramento continuam.
- **Biblioteca:** `avaliacoes.html` permite criar/duplicar/publicar provas; selecionar uma avaliação para a turma não altera a prova nem publica automaticamente uma avaliação desativada.
- **Persistência:** `class_current_exam` tem um vínculo por turma e não move ou apaga tentativas. A troca não é permitida com provas em andamento ou alunos ainda ativos no pátio; autorizações antigas não são reutilizadas. Resultados e histórico permanecem vinculados à avaliação original.

**Migrações:** `025_turma_avaliacao_atual.sql` (vínculos e RPCs), `026_diretorio_publico_turmas.sql` (seleção pública), `027_troca_turma_segura.sql` (guardas de troca e limpeza de autorizações), `028_desativar_vinculo_legado.sql` (retirada da antiga RPC de alteração direta). Implementadas no Supabase exclusivo do Modo Prova. Nenhuma tabela de notas/questões foi apagada.

**Testes:** `tests/class-routing.test.cjs` cobre roteamento público, página da turma e interação simulada no painel; `tests/class-routing-db.sql` faz associação, ingresso, prevenção de duplicidade, troca segura, revogação de autorização e preservação em `BEGIN/ROLLBACK`. O workflow testa o PostgreSQL isolado. Ainda é necessária a homologação visual completa em navegadores reais antes do uso com a turma.

**Endereços de referência:**
- Entrada geral: https://wes-snk.github.io/aplicacao_modo_prova/
- Professor: https://wes-snk.github.io/aplicacao_modo_prova/professor.html
- Turma TESTE: https://wes-snk.github.io/aplicacao_modo_prova/turma.html?turma=TESTE
- Turma regular: https://wes-snk.github.io/aplicacao_modo_prova/turma.html?turma=1%C2%BA%20INF%20-%20B

---

## O que esta versão faz

- acesso por código individual;
- funciona em Firefox/Chrome/Chromium no Ubuntu;
- tela cheia;
- cronômetro;
- questões em ordem individualizada por tentativa;
- uma questão por vez;
- salvamento automático;
- cache local quando a internet oscila;
- sincronização quando a conexão retorna;
- bloqueio de copiar/colar, menu de contexto e alguns atalhos;
- detecção de saída de aba/tela cheia;
- registro central de ocorrências;
- encerramento automático ao atingir o limite;
- correção automática de questões objetivas;
- painel web do professor;
- exportação CSV;
- nenhum programa precisa ser instalado no laboratório.

## Limitação técnica importante

Uma página web **não consegue impedir o Ubuntu de executar Alt+Tab, abrir outro programa ou usar outro dispositivo**.
Ela consegue detectar a perda de visibilidade/tela cheia e registrar a ocorrência.

Por isso, a segurança depende da combinação:

1. aplicação web;
2. questões/alternativas variadas;
3. tempo de prova;
4. fiscalização;
5. regras claras;
6. registro de eventos.

## Arquivos

- `index.html` — prova do aluno
- `professor.html` — painel do professor
- `assets/config.js` — configuração do Supabase e da prova
- `assets/student.js` — lógica da prova
- `assets/professor.js` — painel
- `assets/styles.css` — interface
- `supabase/schema.sql` — banco e funções
- `supabase/sample_data.sql` — dados de teste
- `supabase/student_import_template.csv` — modelo de lista de estudantes

## 1. Criar o banco no Supabase

1. Crie um projeto em https://supabase.com
2. Abra **SQL Editor**.
3. Execute todo o conteúdo de `supabase/schema.sql`.
4. Execute `supabase/sample_data.sql`.
5. Em **Authentication > Users**, crie o usuário do professor com e-mail e senha.
   - O painel aceita qualquer usuário autenticado do projeto.
   - Não crie contas para os alunos: eles entram por código.

## 2. Configurar a aplicação

No Supabase, acesse **Project Settings > API**.

Copie:
- Project URL
- `anon` public key

Edite `assets/config.js`:

```js
window.APP_CONFIG = {
  supabaseUrl: "https://SEU-PROJETO.supabase.co",
  supabaseAnonKey: "SUA_CHAVE_ANON",
  examSlug: "4bim-1b-2026",
  appTitle: "Modo Prova — Técnico em Informática"
};
```

A chave `anon` pode aparecer no navegador. Ela não é uma senha administrativa.
O esquema bloqueia acesso direto às tabelas e usa funções controladas.

**Nunca coloque `service_role` no site.**

## 3. Testar antes de publicar

Você pode abrir `index.html` diretamente para testar a interface, mas as chamadas ao banco dependem de conexão.

Para um teste mais fiel, publique a pasta inteira em um serviço de hospedagem estática com HTTPS.

Opções comuns:
- GitHub Pages
- Netlify
- Cloudflare Pages
- Vercel (site estático)

O aluno acessará apenas uma URL, por exemplo:

`https://sua-prova.exemplo/`

O professor acessará:

`https://sua-prova.exemplo/professor.html`

## 4. Teste de demonstração

Os códigos criados por `sample_data.sql` são:

- `1B-A001`
- `1B-A002`
- `1B-A003`

Apague/substitua esses registros antes da prova real.

## 5. Cadastrar os estudantes

Cada estudante precisa de:

- `access_code`
- `name`
- `class_group`

Exemplo SQL:

```sql
insert into public.students(access_code,name,class_group) values
('1B-0001','Nome do estudante','1º INF'),
('1B-0002','Outro estudante','1º INF');
```

Não use CPF, matrícula oficial ou outro identificador sensível como código.
Prefira códigos aleatórios ou internos à avaliação.

## 6. Cadastrar questões

Cada questão pertence a uma prova.

Questão objetiva:

```sql
insert into public.questions(
  exam_id,position,type,stem,options,correct_answer,points
)
select
  id, 1, 'objective',
  'Enunciado da questão',
  '[{"key":"A","text":"Alternativa A"},{"key":"B","text":"Alternativa B"}]'::jsonb,
  'B',
  1
from public.exams
where slug='4bim-1b-2026';
```

Questão aberta:

```sql
insert into public.questions(
  exam_id,position,type,stem,options,correct_answer,points
)
select
  id, 2, 'open',
  'Explique...',
  '[]'::jsonb,
  null,
  0
from public.exams
where slug='4bim-1b-2026';
```

Nesta versão, questões abertas aparecem no painel, mas não recebem nota automática.

## 7. Configurar duração e ocorrências

```sql
update public.exams
set duration_minutes = 50,
    max_occurrences = 3,
    is_active = true
where slug = '4bim-1b-2026';
```

Para abrir/fechar por horário:

```sql
update public.exams
set opens_at  = '2026-12-15 07:00:00-03',
    closes_at = '2026-12-15 12:00:00-03'
where slug = '4bim-1b-2026';
```

## 8. Como funciona uma ocorrência

Enquanto a prova está ativa, são observados principalmente:

- aba fica oculta (`visibilitychange`);
- saída do modo tela cheia.

Eventos que acontecem praticamente juntos são deduplicados para evitar que uma única troca de aba conte duas vezes.

Exemplo:
- 1ª ocorrência: registra e avisa;
- 2ª ocorrência: registra e avisa;
- 3ª ocorrência: encerra automaticamente, se `max_occurrences = 3`.

O painel permite ver o horário e a questão em que o evento ocorreu.

## 9. Internet instável

Cada resposta é:
1. guardada no navegador;
2. enviada ao Supabase.

Se a conexão cair, a aplicação mantém a resposta localmente e tenta sincronizar quando a internet voltar.

Antes de usar em prova real, teste no laboratório:
- acesso ao domínio do site;
- acesso a `*.supabase.co`;
- tela cheia no navegador;
- estabilidade do Wi-Fi/rede cabeada;
- relógio dos computadores.

## 10. Recomendações para aplicação real

Faça uma simulação curta com a turma antes da avaliação oficial.

Sugestão:
- 5 questões de treinamento;
- 10 minutos;
- aluno aprende a entrar, responder, voltar e finalizar;
- demonstrar o que acontece quando sai da aba.

Isso reduz ocorrências acidentais no dia da prova.

## 11. Reiniciar tentativa de um aluno

A versão MVP permite uma tentativa por estudante/prova.

Para apagar uma tentativa de teste:

```sql
delete from public.attempts
where id = 'UUID_DA_TENTATIVA';
```

As respostas e os eventos são removidos automaticamente (`ON DELETE CASCADE`).

## 12. Próximas evoluções possíveis

- editor de provas no próprio painel;
- importação de estudantes por CSV;
- banco de questões;
- sorteio de N questões de um banco maior;
- pontuação manual para questões abertas;
- liberação individual de nova tentativa;
- geração de relatório PDF;
- múltiplas turmas e disciplinas;
- histórico de avaliações.


## Atualização — Avaliação bimestral e simulado contextualizados (novembro/2026)

- Executar `migration_005_editor_objetivo_simulado.sql` e, depois, `migration_006_questoes_enem.sql` no Supabase correspondente à **aplicação de provas**. A migração 006 acrescenta cinco alternativas (A–E) e justificativas às questões e preserva a função antiga para compatibilidade com clientes já carregados.
- As avaliações do quarto bimestre são **independentes** da prova de demonstração original. Os slugs são `simulado-4bim-1b-2026` e `prova-4bim-1b-2026`.
- A aplicação usa `?avaliacao=simulado` ou `?avaliacao=prova` ao final da URL de `index.html`; o painel `professor.html` aceita os mesmos parâmetros. Sem parâmetro, continua abrindo a avaliação original `4bim-1b-2026`.
- As novas avaliações são inicialmente criadas **inativas**, para revisão pedagógica e definição das janelas de aplicação. A prova não revela gabarito ao aluno; o simulado libera correção comentada somente após a finalização.
- As perguntas são originais, com textos-base, interpretação, situação-problema e cinco alternativas. Os 40 enunciados e respectivos gabaritos foram cadastrados diretamente no Supabase e não são publicados no repositório público.


### Ajuste da prova por orientação da escola — 18/11/2026

- **Prova bimestral:** 40 questões objetivas contextualizadas, com cinco alternativas e 10 questões por área (Lógica de Programação; HTML/CSS; Arquitetura e Manutenção; Planejamento de Carreira e IA).
- **Simulado:** mantém 20 questões; o banco é independente da prova.
- **Tempo provisório da prova:** 120 minutos para acomodar os enunciados interpretativos; confirmar com a coordenação escolar antes de ativar.
- **Pontuação:** 1 ponto por questão (40 pontos brutos); revisar a conversão para a nota oficial conforme o critério da escola.
- **Segurança:** prova e simulado permanecem inativos e seus enunciados e gabaritos são armazenados somente no Supabase, não neste repositório público.


## Simulado de revisão — 1º de dezembro de 2026

O **Modo Simulado** usa a mesma interface da prova, com banco de questões e tentativas independentes.

- **Aluno:** `https://wes-snk.github.io/aplicacao_modo_prova/?avaliacao=simulado`
- **Professor:** `https://wes-snk.github.io/aplicacao_modo_prova/professor.html?avaliacao=simulado`
- **20 questões objetivas**, com quatro alternativas (A–D), uma por página.
- **Distribuição:** 5 de Lógica, 5 de HTML/CSS, 5 de Arquitetura e Manutenção e 5 de Planejamento de Carreira/IA.
- **Duração:** 120 minutos, com limite de 4 ocorrências, conforme as configurações mais recentes do professor; ambas podem ser ajustadas antes de haver tentativas.
- **Correção pedagógica:** somente após a finalização, com pontuação total, percentual de acertos, gabaritos, justificativas e resumo por disciplina.
- **Controle de aplicação:** simulado permanece **desativado** até revisão e liberação pelo professor para 01/12/2026. A data no título **não ativa automaticamente** a aplicação.
- **Sigilo:** não incluir enunciados, alternativas, gabaritos ou tokens de estudantes no repositório público. Os dados avaliativos são mantidos no Supabase.

O módulo simulado não altera o banco da prova de 40 questões em 03/12/2026.


## Banco reutilizável de questões e controle de tempo — novembro/2026

Migração: `migration_007_banco_questoes_tempo.sql` (já aplicada ao projeto de provas, não ao CulturaFlow).

### Banco de questões

- A seção **Banco de questões**, no painel autenticado do professor, permite **pesquisar por palavras**, **filtrar por disciplina**, **visualizar enunciado/gabarito**, **cadastrar questões próprias** e **adicionar cópias a qualquer avaliação editável**.
- A biblioteca foi inicializada com **65 questões objetivas existentes**: 15 por cada uma das quatro áreas e 5 questões anteriores na categoria Geral.
- Os itens permanecem na biblioteca mesmo que sejam removidos das avaliações. O gatilho de auditoria registra também o conteúdo **antes e depois** de edições, como versões independentes, sem sobrescrever os registros anteriores.
- Os bancos de aplicação e o banco reutilizável têm finalidades distintas: a **prova/simulado** contém suas próprias cópias e tentativas; a **biblioteca** guarda as versões para usos futuros.
- Questões com quatro alternativas (A–D) ou cinco (A–E) são preservadas e podem ser reutilizadas nas avaliações atuais.
- Se já houver tentativas registradas, a composição da avaliação permanece editável, mas o professor recebe um alerta sobre o impacto potencial em provas em andamento. As notas já finalizadas continuam preservadas no histórico.
- O banco contém enunciados, alternativas, gabaritos e justificativas **somente no Supabase**. Não publicar dados de questões no GitHub; as funções de consulta/reutilização exigem uma sessão autenticada e não disponibilizam SELECT direto nas tabelas.

### Tempo de aplicação

No painel, **Configurações da avaliação > Duração da avaliação**, escolher:

- 30, 45, **60**, **90**, **120**, 180 ou 240 minutos;
- **Sem limite de tempo** (duração NULL, sem cronômetro e sem encerramento automático por prazo);
- **Outro tempo**, entre 5 e 300 minutos.

O aluno recebe a duração correta nas regras iniciais; quando não existe limite, o cronômetro fica oculto. A detecção de ocorrências e a finalização manual continuam funcionando. Depois que uma avaliação receber tentativas, sua duração e seu modo ficam bloqueados para preservar as condições de aplicação.

### Precauções

- Os bancos atuais das avaliações foram preservados. A alteração de duração só é feita quando o professor clica em **Salvar configurações**; as alterações não salvas não são descartadas pela atualização automática.
- A publicação de código e a aplicação da migração **não ativam** o simulado nem a prova, que permanecem inativos até revisão final.
- Os testes de inclusão e ausência de prazo foram realizados dentro de transações revertidas, sem gerar tentativas ou acrescentar questões às avaliações reais.
- Antes da aplicação com a turma, realizar a homologação funcional no navegador e confirmar o tempo disponível com a escola.


## Questões contextualizadas com leitura e dificuldade — novembro/2026

A migração `migration_008_quatro_alternativas_dificuldade.sql` foi aplicada ao Supabase da aplicação Modo Prova.

### Padrão pedagógico

- Questões autorais, com texto-base e comando interpretativo ou problema aplicado, inspiradas **na estrutura de questões do ENEM**, sem copiar trechos protegidos de provas ou atribuir fontes inexistentes.
- O editor e o banco agora permitem **4 alternativas (A–D)**, novo padrão, ou **5 alternativas (A–E)** para preservar a compatibilidade.
- Campo de dificuldade: **Fácil**, **Média** e **Difícil**; questões anteriores permanecem sem classificação, pois não foram reavaliadas retroativamente.
- Filtros por disciplina, texto e nível de dificuldade; contagem por nível no painel das questões ativas da avaliação.
- Uma questão selecionada do banco mantém seu nível de dificuldade ao ser copiada para uma avaliação.

### Primeiro conjunto de revisão

Foram incluídas **20 questões autorais** no banco, com distribuição:

| Área | Fácil | Média | Difícil | Total |
| --- | ---: | ---: | ---: | ---: |
| Lógica de Programação | 2 | 2 | 1 | 5 |
| HTML/CSS | 2 | 2 | 1 | 5 |
| Arquitetura e Manutenção | 2 | 2 | 1 | 5 |
| Planejamento de Carreira e IA | 2 | 3 | 0 | 5 |
| **Total** | **8** | **9** | **3** | **20** |

O novo conjunto tem cinco gabaritos em cada letra A, B, C e D, questões com justificativa e textos-base próprios. Os 65 itens anteriores foram mantidos, totalizando **85 questões** no banco.

Na criação desse primeiro lote, as questões ficaram apenas no banco para revisão. A seleção definitiva do simulado de 01/12/2026 é documentada na seção de preparação final abaixo. A prova oficial permanece com suas 40 questões, sem alterações, e continua inativa.

### Orientação de uso

Acesse `professor.html?avaliacao=simulado`, entre com a conta de professor, procure no Banco de questões por **“Questões autorais — estilo ENEM (revisão 2026)”**, utilize os filtros de disciplina e dificuldade e pré-visualize as alternativas. Ao decidir quais itens serão usados, utilize **Adicionar à avaliação**. A seleção copia o item; a biblioteca permanece intacta.

**Cuidado:** não publicar enunciados e gabaritos no repositório público; o conjunto reside exclusivamente no Supabase. Testes de inclusão e edição realizados em transações revertidas não alteraram as avaliações existentes.


## Segundo lote de questões contextualizadas — novembro/2026

O banco permanente recebeu **mais 20 questões originais** em estilo interpretativo e contextualizado, classificadas pela origem `Questões autorais — estilo ENEM (revisão 2026, lote 2)`. Os enunciados e gabaritos permanecem exclusivamente no Supabase, não neste repositório público.

| Disciplina | Fáceis | Médias | Difíceis | Total |
| --- | ---: | ---: | ---: | ---: |
| Lógica de Programação | 2 | 2 | 1 | 5 |
| HTML/CSS | 2 | 2 | 1 | 5 |
| Arquitetura e Manutenção | 2 | 3 | 0 | 5 |
| Planejamento de Carreira e IA | 2 | 2 | 1 | 5 |
| **Total** | **8** | **9** | **3** | **20** |

Os assuntos complementam o primeiro lote: tipagem e identificadores, sequenciamento e planilhas, conversão numérica e decisões; navegação, semântica e correções de HTML/CSS; recursos on-board e off-board, fonte de alimentação, cabeamento, CPU/GPU e paginação; carreiras, jogos digitais, computação forense e verificação de imagens sintéticas.

**Total atual do banco: 105 questões** (65 anteriores + 20 do primeiro lote + 20 do segundo). Questões já utilizadas em avaliações não foram alteradas. Ambas as avaliações oficiais permanecem desativadas até liberação do professor.

### Filtros de dificuldade no painel

O painel agora oferece os níveis **Fáceis / Médias / Difíceis / Sem classificação** em dois contextos:

- **Questões da avaliação**: filtro visual da lista e da pré-visualização das questões ativas; não remove nem altera as questões e preserva sua posição original.
- **Banco de questões**: filtro de busca na biblioteca, combinável com disciplina e texto; selecionar uma questão e adicioná-la à avaliação apenas cria uma cópia.

O formulário também permite informar a dificuldade ao criar uma questão. As questões antigas não são classificadas automaticamente. A distribuição de níveis deve ser revisada pelo professor antes da aplicação, pois se trata de classificação pedagógica inicial.

O novo lote foi validado quanto a alternativas A–D, gabarito, justificativas, níveis, distribuição por disciplina e balanceamento das respostas. A homologação funcional no navegador segue recomendada antes da publicação para estudantes.


## Preparação final do simulado de 01/12/2026 — ponderação de dificuldade

**Situação:** composição concluída e testada; **não ativar antes da aplicação com a turma**.

### Distribuição

| Disciplina | Fáceis | Médias | Difíceis | Total |
| --- | ---: | ---: | ---: | ---: |
| Lógica de Programação | 2 | 2 | 1 | 5 |
| HTML/CSS | 2 | 2 | 1 | 5 |
| Arquitetura e Manutenção | 2 | 2 | 1 | 5 |
| Planejamento de Carreira e IA | 2 | 3 | 0 | 5 |
| **Total** | **8** | **9** | **3** | **20** |

- **Proporções:** 40% fáceis, 45% médias, 15% difíceis. A ponderação se refere à quantidade de questões, não à pontuação diferenciada.
- **Pontuação:** 1 ponto por questão; resultado de 0 a 20 pontos, percentual de acertos e correção por disciplina.
- **Alternativas:** A–D, uma resposta correta por questão; cinco respostas corretas em cada letra no conjunto total. Enunciados, gabaritos e justificativas residem apenas no Supabase.
- **Ordem e temas:** posições 1–5: Lógica (binário, sequência, variáveis, planilhas e decisões); 6–10: HTML/CSS (estrutura, cores, estilo inline, imagens e interpretação de código); 11–15: Hardware (RAM/SSD, drivers, cabos, paginação e diagnóstico de GPU); 16–20: Carreiras/IA (jogos, apresentações, forense, imagens sintéticas e impactos ambientais).
- **Tempo e ocorrências:** **120 minutos e limite de 4 ocorrências**, preservados conforme última configuração já encontrada no banco. O professor pode alterar esses valores em **Configurações da avaliação** antes que haja tentativas.
- **Ativação:** o simulado **continua desativado**, sem abertura automática, apesar da data no título. No painel do professor, escolher **Simulado 01/12 (preset)** e usar **Colocar simulado online**, confirmando a ação. Após a aplicação, usar **Tirar simulado do ar**. A opção antiga de marcar **Avaliação ativa** e salvar também continua disponível.
- **Avaliação oficial:** prova bimestral de 40 questões, 120 minutos e configurações próprias; **nenhuma questão ou configuração da prova oficial foi alterada**.

### Preservação e testes

- As 20 perguntas que ocupavam anteriormente o simulado continuam no **banco de questões**; as questões atualmente aplicadas foram selecionadas dentre os dois lotes autorais. Nenhuma questão foi transferida por exclusão do banco.
- O banco contém **105 questões distintas**. A migração `migration_009_normalizacao_fingerprint.sql` corrige a normalização de pontos (1 versus 1,00) nos identificadores de conteúdo; 20 cópias redundantes geradas na substituição foram consolidadas, sem perda de conteúdo distinto.
- **Teste transacional de ponta a ponta pelo backend:** autenticação do aluno fictício, recebimento de 20 itens A–D, início do cronômetro, registro de resposta, envio e resultado comentado de 1/20 concluídos com sucesso. Todos os dados e a ativação provisória do teste foram revertidos (**ROLLBACK**). Não foram deixadas tentativas cadastradas.
- **Homologação visual no navegador:** ainda recomendada antes da aplicação. Evitar realizar teste completo no próprio simulado com um aluno real, pois uma tentativa registrada bloqueia o ajuste posterior da composição.

**Links de aplicação:**
- Professor: https://wes-snk.github.io/aplicacao_modo_prova/professor.html?avaliacao=simulado
- Aluno: https://wes-snk.github.io/aplicacao_modo_prova/?avaliacao=simulado

O limite e a duração atuais podem ser modificados no painel. A escolha de 120 minutos foi preservada, não definida automaticamente pela nova ponderação.

## Preset de publicação rápida do simulado — 24/11/2026

O menu do painel do professor passou a destacar **Simulado 01/12 (preset)**. Ao selecioná-lo e autenticar-se, aparece uma seção **Publicação rápida** com:
- estado atualizado **Fora do ar / Online para alunos**;
- quantidade de questões, tempo e limite de ocorrências salvos no banco;
- botão único de alternância **Colocar simulado online / Tirar simulado do ar**, com confirmação antes da mudança;
- link **Abrir link do aluno**, sem revelar respostas ou configurações internas.

O botão usa a função `public.teacher_set_simulado_online(boolean)`, cuja migração é `migration_010_preset_publicacao_simulado.sql`. Essa função altera **somente `exams.is_active` do slug `simulado-4bim-1b-2026`**, sem editar parâmetros, questões, respostas, tentativas ou a prova oficial. Exige sessão autenticada de professor conforme o mecanismo existente. A liberação é recusada se a composição do preset não corresponder às **20 questões ativas e objetivas de A–D, com justificativa, peso 1, distribuição 8/9/3 e cinco gabaritos em cada alternativa**.

Valores do preset armazenados no banco na implementação: **20 questões, 120 minutos, 4 ocorrências**. O botão usa o tempo e limite já configurados e **não os redefine**, de modo que alterações salvas previamente no formulário permanecem respeitadas. Alterações não salvas são sinalizadas ao professor antes da ação. O formulário é sincronizado com o novo estado para evitar que um salvamento posterior reverta a publicação inadvertidamente.

**Operação no dia 1º de dezembro:** entrar em `professor.html?avaliacao=simulado`, escolher o preset (caso ainda não selecionado) e clicar em **Colocar simulado online**, confirmando. Enviar o link de aluno `index.html?avaliacao=simulado`. Encerrada a aplicação, usar o mesmo botão, agora com o texto **Tirar simulado do ar**.

**Validação:** publicação e desativação por RPC autenticada em transação com ROLLBACK, confirmando preservação da prova de 40 questões, título, tempo, limite e tentativas. O simulado **permaneceu inativo** após os testes. A ativação automática por data não foi solicitada nem implementada; a homologação visual pelo professor continua recomendada.


## Prévia completa do modo aluno — professor (24/11/2026)

No painel autenticado do professor, o botão **Testar como aluno** fica à direita do indicador de conexão, perto de **Sair**. Ele abre uma nova aba:

- `preview-aluno.html?avaliacao=simulado` — prévia do simulado de 01/12/2026;
- `preview-aluno.html?avaliacao=prova` — prévia da prova bimestral;
- `preview-aluno.html?avaliacao=anterior` — prévia da avaliação legada.

**Como usar:** entrar no painel do professor, clicar **Testar como aluno**, manter o nome fictício `PROFESSOR — TESTE`, clicar **Continuar**, aceitar as regras e iniciar. Testar a tela cheia, o cronômetro, a navegação, as alternativas, **Revisar depois**, o resumo de questões pendentes e o botão **Finalizar**. No simulado, a correção e as justificativas também são exibidas após o envio **simulado**.

**Segurança / isolamento:** a página de prévia replica a estrutura HTML do aluno, carrega o mesmo `student.js` e utiliza os estilos compartilhados; o módulo `preview-aluno.js` intercepta **todas as chamadas de aluno** (iniciar, salvar, marcar revisão, registrar ocorrência, enviar e corrigir) e as executa exclusivamente em memória no navegador. As **únicas chamadas reais ao Supabase** são `teacher_dashboard` e `teacher_questions`, exigindo autenticação do professor. A prévia pode ser realizada com a avaliação **inativa**, não consome tentativas, não afeta relatórios nem altera a prova oficial.

A prévia tem um aviso permanente identificando que não é uma aplicação real. Seus dados usam um namespace de cache separado no navegador; o cache de tentativas e respostas reais de estudantes nunca é reutilizado. Atualizar a aba reinicia a simulação. As ocorrências, notas e o tempo são calculados localmente — a experiência visual e a navegação são reais, **mas não se trata de um teste de conectividade, persistência ou controle de aplicação com o backend do aluno**. O desempenho pode diferir de uma tentativa real em laboratório. Recomenda-se homologação em navegador antes de disponibilizar aos estudantes.

O botão só aparece depois do login do professor. As telas de prévia não liberam o simulado nem executam qualquer rotina de publicação; o preset **Colocar simulado online** continua separado.


## Gerenciador de avaliações e presets personalizados — 26/11/2026

### Objetivo

O professor pode criar e reutilizar avaliações sem depender de criação manual de registros no Supabase. O módulo é independente da prova bimestral e do simulado de 01/12/2026. Presets são armazenados como avaliações reais (tabela `public.exams`), com registros de propriedade/arquivamento em `public.exam_presets`. Cada criação inicia **inativa**, sem horário de publicação automático.

**Acesso:** no painel autenticado, abrir **Gerenciar avaliações e presets**, na parte superior.

### Funcionalidades

1. **Novo preset:** título (5 a 160 caracteres), modalidade (prova ou simulado), duração (60, 90, 120, 180, outra entre 5 e 300 minutos, ou sem limite), limite de ocorrências (1 a 20). Após clicar **Criar preset desativado**, a interface abre automaticamente o novo painel.
2. **Começar vazio:** adicionar questões manualmente na seção **Banco de questões** do painel, com busca por palavras, disciplina e dificuldade.
3. **Composição automática:** quando o preset está vazio, o professor pode preencher uma matriz de quatro disciplinas por três dificuldades, indicando quantidades de fáceis, médias e difíceis. O padrão inicial é 20 questões (8 fáceis, 9 médias e 3 difíceis); a matriz pode ser livremente modificada de 1 a 80 questões. A montagem seleciona apenas questões válidas e classificadas do banco; se faltarem itens em alguma categoria, a transação é desfeita sem inclusão parcial.
4. **Duplicar:** qualquer avaliação à qual o professor tem acesso pode servir de modelo (questões e configurações). A cópia recebe identificador e link próprios e fica inativa. Nenhuma tentativa é copiada.
5. **Editar:** abrir a avaliação criada e usar as mesmas opções do painel de professor para configurações, questões, gabaritos e filtros. Com tentativas registradas, as alterações de questões permanecem disponíveis mediante alerta de risco; notas já finalizadas não são recalculadas.
6. **Publicar/retirar do ar:** botões específicos da lista, com confirmação, alteram apenas `is_active`. A publicação exige ao menos uma questão objetiva válida e ativa, respeitando questões voluntariamente desativadas. O simulado original de 01/12 mantém seu botão de publicação rápida independente.
7. **Compartilhar/testar:** a listagem traz **Link do aluno**, **Copiar link** e **Prévia do aluno**. A prévia usa a sessão autenticada do professor e não gera tentativas no banco.
8. **Arquivar/restaurar:** não apaga questões nem resultados; para arquivar, o preset deve estar fora do ar e não pode ter tentativas pendentes. A restauração o retorna à lista utilizável.

### Endereços e arquitetura

Cada preset recebe `slug` de formato `preset-<32 caracteres hexadecimais>`, gerado aleatoriamente no servidor. O parâmetro `exame` permite acessar um preset de forma independente:

- Professor: `professor.html?exame=preset-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx`
- Aluno: `index.html?exame=preset-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx`
- Prévia: `preview-aluno.html?exame=preset-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx`

A aplicação aceita apenas slugs de preset com formato válido, evitando trocar silenciosamente para uma avaliação anterior caso o link esteja incorreto. O servidor também verifica se a avaliação existe e está disponível antes de permitir seu início.

Arquivos principais:
- `presets.js`: listagem, formulário de criação, clonagem, matriz de distribuição, publicação e arquivamento.
- `professor.html`: seção **Gerenciar avaliações e presets** e controles do módulo.
- `professor.js`: eventos de login e navegação para a prévia personalizada, mantendo o gerenciador de questões existente.
- `config.js`: leitura do parâmetro seguro `?exame=`, sem remover os links legados `?avaliacao=simulado` e `?avaliacao=prova`.
- `preview-aluno.js`: suporte à prévia dos novos slugs, com ações locais sem escrita de tentativa.
- `migration_011_gerenciador_presets.sql`: tabela e operações autenticadas.
- `migration_012_publicacao_questoes_ativas.sql`: validação de publicação baseada nas questões efetivamente ativas.

### Integridade e segurança

A tabela de propriedade dos presets está sob RLS, sem acesso direto para usuários `anon` ou `authenticated`. As operações específicas do módulo usam funções autenticadas e verificam `created_by = auth.uid()` nos presets personalizados. As avaliações preexistentes continuam separadas e disponíveis para consulta e duplicação conforme o painel existente. Não publicar gabaritos, dados pessoais, tokens ou enunciados no GitHub.

Foram testados no Supabase, em transações revertidas: criar vazio, montar 20 questões na matriz 8/9/3, publicar, desativar, duplicar, arquivar, restaurar, rejeitar publicação sem questões, ignorar questões marcadas inativas na validação e bloquear a publicação de um preset de outro proprietário. Nenhuma avaliação fictícia ou tentativa foi mantida.

**Validação pendente:** conferência visual em navegador/GitHub Pages, incluindo login e links dinâmicos, antes de aplicar um preset novo a estudantes. Não confundir a prévia em memória com uma tentativa real de homologação do backend. O status dos três exames legados não foi alterado durante a implementação.


## Organização modular do painel do professor — branch de homologação

A página de login `professor.html` foi simplificada: exibe exclusivamente o formulário de autenticação e informações de acesso. Presets, controles, listagem de questões e dados de estudantes somente aparecem após o login, em páginas específicas.

- `painel.html`: acompanhamento da aplicação, turma, autorização individual, ocorrências e resultados.
- `questoes.html`: questões pertencentes à avaliação e banco reutilizável.
- `avaliacoes.html`: preparação de avaliações, presets, regras, tempo e publicação.
- `alunos.html`: cadastro de estudantes, turma e situação cadastral.

Para evitar HTML duplicado, o arquivo `professor-shell.html` reúne a estrutura que os scripts existentes utilizam, e `teacher-pages.js` controla autenticação, navegação e visibilidade da área selecionada. `teacher-login.js` autentica e redireciona para a página solicitada, com validação de rota interna.

A navegação preserva os parâmetros `?avaliacao=simulado`, `?avaliacao=prova` e `?exame=preset-...`. Os presets continuam sendo criados e duplicados na área **Avaliações e presets**, enquanto a edição manual de questões ocorre em **Questões**.

As mudanças estão exclusivamente na branch `feature/sala-espera-monitoramento-gather`, vinculada ao PR em rascunho #2. Não foram integradas à `main`, nem aplicaram alterações ao banco do Modo Prova. Verificações para a aprovação manual: `docs/HOMOLOGACAO_SUPERVISAO.md`.


## Controle de entrada em duas etapas (migração 018)

O modo supervisionado passa a usar **duas autorizações individuais independentes**, gerenciadas na página `painel.html`, na avaliação selecionada:

1. **Permitir sala de espera:** após o aluno informar o nome completo, o professor permite sua entrada no mapa lúdico da escola. Sem essa liberação, o aluno permanece numa tela de espera sem acesso ao pátio, seus avatares nem as questões.
2. **Liberar prova:** o professor libera o acesso às questões daquele aluno. A liberação pode ocorrer antes ou depois da entrada na sala, mas **não substitui a autorização do pátio**. A avaliação também precisa estar publicada.
3. O cronômetro e a tentativa só começam depois que o aluno entra na prova e confirma as regras.

O nome é a única identificação exigida no ingresso. O campo **código individual** e a opção de gerar códigos foram retirados da UI; o banco deixa de exigir códigos e limpa valores previamente emitidos. O endpoint que emite novos códigos é removido e a configuração antiga que permitia obrigatoriedade de código não pode mais ser utilizada.

O professor dispõe de dois botões por estudante, com ações de bloqueio/revogação correspondentes. A opção de liberação coletiva de prova só se aplica aos alunos efetivamente presentes. A supervisão continua opt-in por avaliação; as provas não supervisionadas seguem o fluxo anterior.

**Limitação:** identificação apenas pelo nome não autentica a identidade de quem digita. Em aplicação presencial, o professor deve conferir quem utiliza cada terminal. Nenhum sistema pode afirmar, apenas pelo nome digitado, que a pessoa é de fato aquele aluno.

Arquivo da migração: `migrations/018_duas_permissoes_sem_codigos.sql`. Testes: `tests/supervision-two-gates.sql` e `tests/supervision.test.cjs`.


## Sala de espera 2D imersiva — mapa inspirado em jogos sociais

O módulo `lobby.js` usa `school-map.svg` como cenário de **escola virtual visto de cima**. É um mapa original com pátio, árvores, quadra, portaria, corredor, computadores no laboratório e biblioteca. Os avatares são desenhados por HTML/CSS, posicionados pelo estado de presença devolvido pela RPC `student_lobby_state`. A movimentação permanece salva pelo serviço `student_lobby_move`.

Na avaliação supervisionada, o estudante entra diretamente no mapa após informar o nome, sem acessar questões. O professor utiliza apenas **Liberar prova**. O cenário não afeta as questões, o cronômetro, a política de tela cheia da prova nem os dados existentes.

**Comandos:** setas do teclado, W/A/S/D, botões direcionais ou clique/toque no mapa para caminhar. A movimentação por clique é interpolada em pequenos passos e interrompida ao usar manualmente um comando de movimento.

**Tela cheia:** botão **⛶ Tela cheia** no cabeçalho da sala, ou tecla F enquanto estiver no mapa. O elemento completo `#screenLobby` usa a Fullscreen API, incluindo mapa, controles e avisos. Quando a API não é permitida (por exemplo, em alguns navegadores móveis), a interface usa um modo imersivo por CSS, sem ocultar os controles. Escape ou o próprio botão deixam o modo imersivo. Ao avançar às regras, o módulo sai da tela cheia da sala; o modo de prova permanece independente.

**Acessibilidade:** a sala utiliza mapa ampliado, controles por teclado e botões de direção, além de avisos textuais de autorização. O `school-map.svg` não depende de CDN, sprite externo, biblioteca gráfica ou serviços pagos. A sala utiliza as rotinas de presença já existentes no Supabase; não houve migrações.

**Validação manual:** abrir o link do laboratório de testes como aluno; verificar se a escola ocupa boa parte da largura; usar setas/WASD, clique, F, botão de tela cheia e sair da tela cheia; conferir o comportamento em outro navegador e com tela pequena; liberar a prova pelo painel e confirmar que as regras aparecem normalmente após fechar a sala. Verificar que a tela cheia da prova não contabiliza a saída da sala anterior como ocorrência.


## Notificações e curiosidades na sala de espera (26/11/2026)

A sala de espera supervisionada apresenta 20 curiosidades curtas e autossuficientes sobre lógica de programação, hardware, redes, desenvolvimento web e história da computação. São frases educativas, não são questões da avaliação. Os conteúdos permanecem em `lobby-curiosities.js`, sem chamadas externas nem personalização por aluno.

A primeira curiosidade aparece imediatamente quando o estudante entra na sala de espera. O botão **Outra curiosidade** mostra um novo fato; durante a espera, outro fato aparece a cada aproximadamente 24 segundos após a última mudança. A ordem é embaralhada, sem repetição até completar o ciclo. A rotação cessa quando a prova está liberada, para não dispersar o aluno.

Quando a autorização de início chega por `student_lobby_state`, `lobby.js` exibe uma notificação destacada **Sua prova foi liberada!**, com instrução para clicar em **Entrar na avaliação**. O aviso aparece uma vez por entrada na sala e pode ser dispensado, sem modificar a autorização nem iniciar a prova. A sala mantém o mapa ampliado e a opção de tela cheia. Não há novos endpoints, tabelas, questionários ou dependências.

**Validação recomendada:** entrar no laboratório com o aluno de teste; conferir a primeira curiosidade e o botão seguinte; aguardar a troca automática; liberar pelo painel de professor em outro navegador e conferir o aviso, botão de entrada e a ausência de repetições após fechar o aviso; confirmar o funcionamento do mapa em tela cheia, a navegação por teclado e a legibilidade dos avisos. A prova continua começando somente após o estudante confirmar as regras.


## Otimização para turmas de aproximadamente 30 alunos e tablets (novembro/2026)

A primeira rodada de otimização prioriza tráfego de presença e movimentação, preservando a lógica de prova. Não envolve migração nem alteração das avaliações publicadas.

**Sala de espera:**
- Intervalo de consulta de presença: **2 s** após a otimização de movimento remoto. Para 30 alunos, são aproximadamente 900 consultas/minuto de presença, sem contar movimentos. A consulta inicial é imediata. Uma consulta lenta não gera outra concorrente; a aba oculta não consulta e atualiza ao voltar.
- Movimentação: `client-performance.js` coalesce posições e limita o envio a aproximadamente um a cada **550 ms**, por cliente, com no máximo uma gravação em curso. A movimentação do próprio avatar continua imediata localmente. Emoções geram prioridade; a última coordenada é mantida.
- Renderização: os mesmos nós HTML dos avatares são reutilizados e reposicionados; apenas entradas/saídas criam ou eliminam nós. O aluno não recebe os nomes dos colegas.
- O mapa SVG continua estático, sem downloads de imagens externas, e o mapa permanece como visualização única.

**Prova e dispositivos:**
- Presença durante prova: heartbeat de 10 s → **15 s**, com prevenção de requisições simultâneas. Estimativa para 30 alunos realizando a prova: 180 → 120 pings/minuto. Isso não altera a correção, as regras, as respostas, as tentativas, o cronômetro nem o registro de ocorrências.
- Tablets: alvos de toque de pelo menos 44 px, campos de alternativas maiores e reorganização da navegação em retrato/paisagem. Não há bibliotecas externas.

**Verificação obrigatória:**
1. `node --test tests/*.test.cjs` (inclui a simulação local de 30 clientes e 600 movimentações, além da regressão de painel, aluno e sala de espera);
2. Github Actions: parser JavaScript e aplicação dos testes SQL em banco PostgreSQL isolado;
3. homologação com usuários reais em computador e tablet, verificando acesso, tela cheia, rede Wi-Fi da escola, salvamento de respostas, retomada de tentativa e finalização.

Os testes simulados validam limites de código e comportamento, **não demonstram** a capacidade real da rede da escola, nem o desempenho efetivo do Supabase durante uma turma simultânea. O servidor continua validando a autorização de início.

## Histórico permanente de notas e finalização segura (27/11/2026)

Migração `migrations/022_historico_notas_imutavel.sql`, aplicada ao Supabase exclusivo da aplicação de provas:

- `public.grade_history` mantém uma linha por tentativa finalizada, com identificação do estudante, prova, nota, data, motivo e cópia das respostas. Não tem FK com exclusão em cascata; sua linha permanece mesmo quando o professor libera nova tentativa do zero.
- A finalização bem-sucedida salva o resultado na tentativa e em seu histórico **na mesma transação**. Caso o histórico não possa ser gravado, a transação falha: não se confirma uma prova sem preservar a nota.
- Repetir `submit_attempt` com o mesmo token devolve a nota anterior sem criar outro registro. Um novo attempt_id de nova tentativa recebe outra linha independente, sem sobrepor a primeira.
- `_grade_attempt` recusa recalcular tentativas concluídas e deixa de aceitar execução anônima direta. Os campos críticos de uma tentativa finalizada e as linhas de `grade_history` são imutáveis.
- `save_answer` e `submit_attempt` bloqueiam a mesma tentativa por transação para evitar que gravações atrasadas alterem a nota calculada.
- `student.js` aguarda envios pendentes e não finaliza voluntariamente enquanto houver resposta não sincronizada; o cache local conserva a resposta em caso de falha de rede.
- O painel do professor exibe **Histórico de notas**, incluindo finalizações anteriores a um reset, e permite exportação em CSV.
- O histórico já recebeu as notas existentes no momento da migração, sem alterar seus valores.

**Testes:** `tests/grade-history.test.cjs` (contratos) e `tests/grade-history-db.sql` (integração transacional com duas finalizações de notas diferentes, reenvio, bloqueios e exclusão da tentativa original). Para execução manual: abrir duas sessões fictícias no laboratório, concluir a primeira e a segunda, verificar a permanência de ambas no histórico e testar a exportação CSV. Não apagar histórico para reiniciar provas.

**Limite da proteção:** essas salvaguardas não substituem backup periódico do banco de dados. Perda de conexão durante uma finalização automática (tempo esgotado ou limite de ocorrências) ainda exige acompanhamento do professor.

## Sala de espera em página própria (27/11/2026)

A navegação do professor inclui `sala-espera.html`, acessível somente após validação da sessão. Esta página concentra o monitoramento da turma (`monitoramento.js`), vínculo da avaliação, autorização de entrada, notificações de ajuda e chat supervisionado (`chat-professor.js`). A separação é de interface e carregamento: as RPCs, o banco, as regras de autorização e a experiência do aluno não foram modificados. O Painel de controle mantém tentativas, ocorrências e histórico permanente de notas; um alerta resumido em amarelo (`teacher-help-summary.js`) consulta apenas os pedidos pendentes da turma vinculada e encaminha à página da sala. Todos os links preservam a avaliação selecionada pela URL. Regressão em `tests/sala-espera-navigation.test.cjs`.

## Edição de questões com tentativas existentes (30/11/2026)

As migrações `023_edicao_questoes_com_alerta.sql` e `024_adicao_questoes_com_tentativas.sql` retiraram a restrição baseada na existência de tentativas das seguintes funções de professor: `teacher_save_question_v3`, `teacher_delete_question`, `teacher_move_question`, `teacher_bank_add_to_exam` e `teacher_preset_autofill`. Autenticação, validação de alternativas, prevenção de questões duplicadas e exigência de preset vazio/desativado para montagem automática permanecem.

Na área **Questões**, o campo `locked` retornado por `teacher_questions` é interpretado como **existência de tentativas**, para mostrar um alerta acessível; não desabilita mais criação, edição, reordenação, exclusão ou inclusão do banco. A montagem automática de um preset vazio com tentativas também mostra aviso, sem ser bloqueada apenas por esse motivo. As avaliações mantêm regras de publicação e autorização já homologadas.

**Risco informado ao professor:** alterações em alternativas, gabaritos, pontuação, ativação ou ordem durante a aplicação podem afetar o conteúdo visto e a correção de alunos que ainda estão realizando a prova. Notas já finalizadas continuam protegidas pelo histórico imutável da migração 022 e não são recalculadas automaticamente. Se desejar manter a mesma versão da avaliação para todos, prefira duplicar o preset antes da alteração.

**Verificações:** `tests/question-edit-warning.test.cjs` testa aviso, habilitação de controles e contratos SQL; `tests/question-edit-after-attempt.sql` e `tests/question-bank-after-attempt.sql` exercitam as operações em transações revertidas com `ROLLBACK`. Estes testes são incluídos no workflow `.github/workflows/supervision-tests.yml` para o PostgreSQL isolado. Não confundir esse aviso com os bloqueios de finalização e persistência de notas, que continuam ativos.


### Atualização 03/12/2026 — turmas, tempo e visualização do painel

- **Alteração de avaliação em uso com confirmação:** na página Turmas, caso haja tentativas preparadas/em andamento ou alunos na sala de espera, o professor recebe um segundo aviso explícito. A confirmação altera apenas a avaliação em uso pela turma, sem apagar tentativas ou notas anteriores. Tentativas iniciadas continuam associadas à avaliação original; a antiga sala deixa de receber novas entradas.
- **Transferência de aluno de teste:** tentativas em estado `ready`, ainda não iniciadas, não impedem correção de turma principal. Tentativas `in_progress` continuam protegidas contra transferências. O cadastro e histórico são preservados, sem duplicidade.
- **Encerramento por tempo:** o cliente finaliza imediatamente quando o cronômetro termina, sem ficar bloqueado por respostas que não puderam ser sincronizadas após o prazo. O banco contém a função interna `_finalize_expired_attempts()`, com `FOR UPDATE SKIP LOCKED` e registro automático no histórico imutável; o agendamento `pg_cron` roda a cada minuto, mesmo com o navegador do aluno fechado. Questões não respondidas são pontuadas como incorretas.
- **Painel de controle compacto:** buscas por nome, situação, 10/20/50 registros por página; dados em andamento primeiro. Histórico permanente de notas fica recolhido por padrão e possui sua própria busca e paginação. As exportações CSV continuam incluindo todos os registros da avaliação selecionada, não apenas a página visível.
- **Migrações necessárias:** `034_troca_confirmada_expiracao_transferencia.sql` e `035_agendamento_expiracao.sql`. Aplicar no projeto Supabase do Modo Prova. A migração 035 requer a extensão `pg_cron`, separada dos testes de integração em PostgreSQL comum.
- **Teste automatizado:** `tests/class-switch-expiration-034-db.sql` confere troca com confirmação, transferência de matrícula com tentativa preparada, reutilização da avaliação original, finalização por prazo, nota de 0 a 10 e preservação do histórico, sem modificar registros reais.


### Atualização 03/12/2026 — três visualizações do Painel de controle

O **Painel de controle** agora possui três abas independentes:

1. **Acompanhamento ao vivo:** quadro de presença, progresso, tempo restante, pedidos de ajuda e liberação dos alunos. O monitoramento deixa de consultar a sala periodicamente quando a aba não está selecionada.
2. **Resultados da avaliação:** mantém a tabela de tentativas da avaliação em uso, controle de continuidade/nova tentativa, ocorrências, filtros, paginação e o histórico específico da avaliação (recolhível).
3. **Histórico geral:** consulta consolidada da tabela imutável `grade_history`, abrangendo todas as turmas e avaliações; filtros por nome, turma e avaliação, paginação no Supabase e exportação de todos os resultados filtrados em CSV. Não carrega respostas ou gabaritos.

**Implementação:** `teacher-dashboard-views.js` controla as três abas, carrega o histórico geral somente quando aberto e respeita a sessão autenticada. A migração `migrations/036_historico_geral_paginado.sql` cria a RPC `teacher_grade_history_overview`, concedida somente ao perfil autenticado de professor, com limitação de até 100 resultados por requisição. A visualização não altera provas, notas, respostas ou históricos; os dados são extraídos da tabela histórica permanente. Testes: `tests/teacher-dashboard-views.test.cjs` e `tests/general-grade-history-036-db.sql`.

**Troca de avaliação com tentativas ativas:** segue disponível a ação confirmada `teacher_class_set_exam(p_class_group,p_exam_slug,p_confirm_active)`. Quando existem tentativas preparadas/em andamento ou estudantes presentes na sala, o professor precisa autorizar explicitamente a troca. As tentativas já iniciadas permanecem ligadas à avaliação original, mas a turma passa a utilizar a nova avaliação; nenhum resultado existente é excluído.


### Anulação das conversões binário/decimal — prova bimestral de 03/12/2026

Por decisão pedagógica, **as questões 2, 5 e 22 da avaliação `prova-4bim-1b-2026` foram anuladas**. A migração `migrations/037_anular_conversoes_binario_decimal.sql` registra os três itens na tabela restrita `exam_question_annulments` e ajusta `_grade_attempt`: cada questão anulada concede **0,25 ponto bruto a todos os estudantes**, mesmo em branco ou com alternativa incorreta (total **0,75 de 10 pontos**). As demais 37 questões continuam sendo corrigidas normalmente. O total da avaliação permanece 10,0.

A migração não edita o texto, a posição, as opções ou os gabaritos das perguntas; não apaga tentativas nem respostas. A correção usa as anulações somente no momento de finalizar e preserva a nota final no histórico permanente. Na instalação, nenhuma prova bimestral havia sido finalizada. A tabela de anulações não concede acesso direto a alunos ou clientes autenticados.

**Testes de regressão:** `tests/annulment-037-fixture.sql` e `tests/annulment-037-db.sql`, incluindo respostas certas, erradas, em branco, outra avaliação sem anulações e arquivamento no histórico.

### Prorrogação do tempo com avaliações em andamento (migração 038)

O professor pode **acrescentar 5, 10, 15, 30 ou 60 minutos** à duração total da avaliação pelo **Acompanhamento ao vivo** ou por **Avaliações e presets → Configurações**. A prorrogação é confirmada antes de salvar. A duração total continua limitada a **300 minutos**. Também é possível escolher uma duração total maior nas configurações (ou retirar o limite de tempo), aumentar o limite de ocorrências, alterar o título e a publicação. Com tentativas existentes, **não é permitido encurtar o prazo, diminuir o limite de ocorrências nem mudar entre prova/simulado**.

A alteração modifica apenas a duração da avaliação em `exams.duration_minutes`, conservando `attempts.started_at`, respostas, ocorrências e histórico. O prazo individual continua sendo **horário original de início + duração total atualizada**. A prorrogação não reabre tentativas encerradas, mesmo quando o encerramento foi automático. O servidor registra as alterações de prazo em `exam_time_extensions`, com data, autor, tempo anterior e tempo novo; essa tabela é restrita, com RLS ativada.

O dispositivo do estudante consulta o prazo atualizado pelo heartbeat a cada 15 segundos. Quando o cronômetro atinge zero, o cliente consulta o servidor antes de enviar a prova. O servidor bloqueia submissões automáticas por prazo antigo, evitando encerramento prematuro por script desatualizado. **Uma aba de aluno aberta antes da publicação desta atualização pode manter o cronômetro antigo na tela até recarregar**, embora o servidor preserve o prazo real. A migração `migrations/038_prorrogacao_avaliacao_em_andamento.sql` deve estar instalada no Supabase para ativar o novo fluxo.

Testes: `tests/time-extension-038-fixture.sql`, `tests/time-extension-038-db.sql` e `tests/time-extension-038-ui.test.cjs`, incluindo prorrogação, limites, proteção contra finalização antecipada, preservação de nota, confirmação do prazo e permissões.


### Revisão pós-prova para avaliações bimestrais (migração 039)

Corrige o comportamento anterior que mostrava a revisão detalhada apenas em simulados. Agora a **prova** também apresenta uma conferência das respostas **assim que o envio é confirmado**. O estudante pode clicar em **Concluir revisão e voltar à sala de espera**; se já retornou ao pátio, encontra o botão **Rever minhas respostas**, inclusive após atualizar a página (na mesma sessão do navegador). A revisão não reabre, reenvia nem modifica tentativas.

**Integridade da aplicação:** após finalizar, o estudante vê a nota individual na escala de 0 a 10, o percentual da pontuação, os enunciados, alternativas, respostas enviadas e indicação de questão anulada. Enquanto o professor não liberar o gabarito, não visualiza alternativas corretas, justificativas nem identificação de acertos/erros por questão. Isso evita divulgar respostas aos colegas ainda em prova. Em **Acompanhamento ao vivo** ou **Avaliações e presets**, o professor poderá acionar **Liberar gabarito aos concluintes** mediante confirmação explícita. Havendo colegas em andamento, o alerta informa o risco de compartilhamento de respostas. A liberação é permanente e passa a mostrar os gabaritos, a identificação de acertos/erros e as explicações ao aluno **somente após finalizar sua tentativa**. A nota e o percentual já aparecem automaticamente na finalização. O simulado permanece com correção automática.

A revisão usa a função `student_exam_review` da migração `migrations/039_revisao_pos_prova_segura.sql`, validando tokens privados de sessão ou do pátio e o status finalizado. Os dados são exclusivamente da tentativa daquele estudante. A liberação é gerenciada pelas funções autenticadas `teacher_exam_review_status` e `teacher_exam_review_release`, com tabela restrita `exam_review_release` (RLS). A consulta não toca o histórico imutável. A opção **Verificar liberação da correção** atualiza a tela sem reiniciar a sessão. Testes: `tests/revisao-pos-prova-039-db.sql` e `tests/revisao-pos-prova-039-ui.test.cjs`.


### Resultado automático e revisão no pátio (migração 040)

A prova apresenta agora o **resultado individual imediatamente após a finalização**, com nota na escala 0–10 e percentual da pontuação, sem exigir liberação docente. A tela usa primeiramente o resultado retornado pela RPC `submit_attempt`, sem esperar pela consulta de 40 questões; em seguida recupera os detalhes da revisão. Se houver oscilação de rede depois da submissão, a nota confirmada continua visível. Para os alunos que já terminaram e estão no pátio, o botão passou a se chamar **Revisar minha prova**, acessando a mesma nota e suas respostas sem reabrir a tentativa.

A migração `migrations/040_resultado_imediato_revisao.sql` libera exclusivamente `score`, `max_score` e `percentage` da **própria tentativa finalizada**, validada pelo token de sessão/pátio. Gabarito, explicações e indicação de acerto/erro permanecem ocultos até o professor liberar a correção conforme a migração 039; a função não altera notas, respostas ou registros históricos. **Alunos com tentativa em andamento não podem consultar a nota.** Testes: `tests/resultado-automatico-040-db.sql` e `tests/resultado-automatico-040-ui.test.cjs`.


### Correção de oscilação do botão de revisão no pátio (03/12/2026)

O botão **Revisar minha prova**, exibido somente a estudantes com tentativa finalizada, agora mantém a visibilidade estável durante as consultas de presença a cada dois segundos. A sala só atualiza os elementos de autorização, revisão e mensagens quando o respectivo estado realmente muda, evitando redesenhos e possível intermitência visual. O estado de tela é reiniciado ao trocar de sessão ou voltar ao pátio. Nenhuma alteração de schema, prova, resposta, nota ou tentativa foi necessária.

Teste de regressão: `tests/lobby-review-stability.test.cjs`, que simula trinta atualizações sem mudança de estado e verifica a permanência do botão.


### Recuperação da tela de resultado após a finalização (03/12/2026)

O registro de notas estava correto, mas estudantes com a prova aberta antes da atualização de interface continuaram usando os scripts já carregados no dispositivo: um deploy não substitui o código JavaScript em uma aba em execução. **Quem já finalizou** pode atualizar o pátio e clicar em **Revisar minha prova**; alunos ainda respondendo não devem recarregar a página.

Para futuras aplicações, o resultado da própria tentativa passa a ter caminhos redundantes de recuperação:
- A confirmação de envio mostra a nota de `submit_attempt` imediatamente, seguida pela revisão obtida da API; encerramentos automáticos por ocorrências consultam o resultado finalizado.
- A recuperação de `resume_attempt` quando o estado já está `submitted` ou `auto_submitted` **não pula mais a tela de resultado**. Ela exibe a nota, sem reabrir o exame.
- Um marcador de revisão pendente é mantido **somente no `sessionStorage` da aba**, sem guardar a nota. Após atualizar a página antes de voltar ao pátio, o aplicativo reconsulta a própria tentativa finalizada usando token privado; o marcador desaparece apenas depois de confirmar o retorno.
- Caso a consulta detalhada falhe, a tela oferece **Verificar resultado**. O pátio também mostra a nota individual, consultada uma vez por sessão concluída, além de **Revisar minha prova**.
- O servidor continua exigindo tokens privados e tentativa encerrada, sem expor gabarito, acertos por questão ou explicações antes da liberação docente. Não há alterações em notas, tentativas, respostas, tempos nem no histórico.

Cobertura: `tests/resultado-recuperacao-posterior.test.cjs`, `tests/resultado-automatico-040-ui.test.cjs`, além dos testes de integração PostgreSQL existentes.


### Recuperação de revisão com autorização do professor (migração 041)

Alunos que **já finalizaram** a avaliação e perderam a sessão anterior, inclusive em outro dispositivo, podem digitar o nome completo cadastrado e clicar em **Já finalizei: solicitar acesso à revisão**. O sistema cria uma solicitação temporária. Em **Painel de controle → Monitoramento** ou **Sala de espera → Monitoramento**, o professor vê o nome e horário e pode **Autorizar revisão** ou **Recusar**, após **confirmar presencialmente a identidade** do aluno. A decisão é registrada no banco. Não é possível abrir outra tentativa por esse fluxo.

O navegador consulta a autorização a cada 5 segundos. Com aprovação, abre a **nota já registrada e a revisão das próprias respostas**, usando a política de proteção de gabarito existente: respostas corretas e explicações só aparecem após liberação docente. O aluno pode encerrar a consulta pelo botão **Encerrar consulta à revisão**; se atualizar a página antes de encerrar, o token temporário guardado no `sessionStorage` permite retomar a consulta enquanto válido. Os pedidos expiram após **45 minutos** e há limite de **4 pedidos por aluno a cada 30 minutos**.

A migração `migrations/041_recuperacao_revisao_autorizada.sql` cria a tabela restrita `exam_review_recovery_requests` (RLS ativo, sem acesso direto de usuários) e cinco funções SQL: solicitação, consulta de status, lista docente, decisão docente e acesso à revisão. O token do pedido é diferente dos tokens originais da prova e do pátio, que **nunca são expostos**. O acesso depende de aprovação docente válida e de tentativa finalizada, apenas para aquela avaliação e estudante. A migração não altera tentativas, notas, respostas nem histórico. Testes automatizados: `tests/review-recovery-041-ui.test.cjs` e `tests/review-recovery-041-db.sql`.


### Correção automática depois de finalizar — 03/12/2026 (migração 042)

**Regra atual, substituindo o bloqueio manual descrito nas migrações 039/040:** assim que uma tentativa de **prova ou simulado** é finalizada, o próprio aluno pode consultar nota, gabarito, identificação de acertos/erros, questões anuladas e explicações. A consulta está disponível na tela de resultado e pelo botão **Revisar minha prova** no pátio. Não há mais ação de **Liberar gabarito aos concluintes** no painel. O acesso à revisão por quem perdeu a sessão continua disponível mediante recuperação autorizada pelo professor e confirmação de identidade, conforme a migração 041; isso é uma operação distinta de liberação de gabarito.

A função `student_exam_review` da migração `migrations/042_correcao_automatica_apos_finalizacao.sql` exige token individual e status `submitted` ou `auto_submitted`. Alunos com tentativa em andamento ou apenas preparada não acessam a correção. A tabela antiga `exam_review_release` é mantida apenas por compatibilidade e não interfere na regra atual; nenhuma nota, resposta, tentativa ou histórico é recalculado.

**Atenção:** alunos que finalizam primeiro podem compartilhar as respostas corretas com colegas ainda em prova. A liberação automática foi adotada por determinação pedagógica expressa.

Cobertura: `tests/correcao-automatica-042-db.sql` e `tests/correcao-automatica-042-ui.test.cjs`, incluindo segurança da sessão, liberação automática, revisão pelo pátio e preservação das notas.


### Filtro por situação no monitoramento ao vivo — 04/12/2026

Nas páginas **Painel de controle → Acompanhamento ao vivo** e **Sala de espera**, o professor pode combinar a pesquisa pelo nome com o seletor **Situação do aluno**: Todos os alunos, Realizando a prova, Aguardando início, Finalizados e Ainda não iniciaram. A seleção atualiza a tabela imediatamente e permanece durante o monitoramento automático (5 s); a legenda informa quantos alunos estão visíveis em relação ao total da turma.

**Realizando a prova** considera o status de tentativa `in_progress`, inclusive caso o aluno esteja momentaneamente sem conexão, para não ocultar tentativas interrompidas. A coluna Conexão permanece visível para identificar isso. O filtro é exclusivamente de apresentação: não modifica autorizações, duração, respostas, tentativas, notas, indicadores globais, liberação coletiva nem exportação CSV (que continua abrangendo todos os alunos). Não requer migração do banco.

Validação: testes executáveis em `tests/monitoramento-runtime.test.cjs`, cobrindo busca combinada, cinco situações, contador, atualização periódica, desconexões, ausência de alunos em prova e integridade da exportação.

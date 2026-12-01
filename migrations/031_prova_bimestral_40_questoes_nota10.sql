-- 031: prova bimestral (03/12/2026) com 40 itens de peso uniforme.
-- Distribuição: 28 fáceis, 10 médias, 2 difíceis (7 fáceis por disciplina).
-- Só altera a prova futura, não o simulado de 01/12 nem notas finalizadas.
DO $migration$
DECLARE v_id uuid;
BEGIN
 SELECT id INTO v_id FROM public.exams WHERE slug='prova-4bim-1b-2026' FOR UPDATE;
 IF v_id IS NULL THEN RAISE EXCEPTION 'Prova bimestral não encontrada';END IF;
 IF EXISTS(SELECT 1 FROM public.attempts WHERE exam_id=v_id)
 THEN RAISE EXCEPTION 'Não é seguro alterar pontos/dificuldade após tentativas';END IF;
 IF (SELECT count(*) FROM public.questions WHERE exam_id=v_id AND active AND type='objective')<>40
 THEN RAISE EXCEPTION 'É necessário manter exatamente 40 questões objetivas ativas';END IF;
 IF (SELECT count(DISTINCT position) FROM public.questions WHERE exam_id=v_id AND active)<>40
 THEN RAISE EXCEPTION 'Posições duplicadas ou inválidas';END IF;
 UPDATE public.questions SET
  difficulty=CASE
   WHEN position IN(20,22) THEN 'dificil'
   WHEN position IN(2,7,19,25,28,29,32,33,35,40) THEN 'media'
   ELSE 'facil'
  END,
  points=0.25
 WHERE exam_id=v_id AND active AND type='objective';
 IF (SELECT count(*) FROM public.questions WHERE exam_id=v_id AND active
      AND difficulty='facil')<>28
 OR (SELECT count(*) FROM public.questions WHERE exam_id=v_id AND active
      AND difficulty='media')<>10
 OR (SELECT count(*) FROM public.questions WHERE exam_id=v_id AND active
      AND difficulty='dificil')<>2
 OR (SELECT sum(points) FROM public.questions WHERE exam_id=v_id AND active)<>10
 THEN RAISE EXCEPTION 'Distribuição ou pontuação inválida';END IF;
END $migration$;

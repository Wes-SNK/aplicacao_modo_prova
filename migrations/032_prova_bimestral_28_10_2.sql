-- 032: revisão de distribuição pedagógica da prova bimestral (03/12/2026).
-- 40 questões já contextualizadas, sem tentativas nesta avaliação.
-- A classificação exige revisão pedagógica no painel antes da aplicação.
DO $exam$
DECLARE eid uuid;cnt int;
BEGIN
 SELECT id INTO eid FROM public.exams WHERE slug='prova-4bim-1b-2026' FOR UPDATE;
 IF eid IS NULL THEN RAISE EXCEPTION 'Prova bimestral não encontrada';END IF;
 SELECT count(*) INTO cnt FROM public.questions WHERE exam_id=eid AND active AND type='objective';
 IF cnt<>40 THEN RAISE EXCEPTION 'Esperadas 40 questões ativas, encontradas %',cnt;END IF;
 IF EXISTS(SELECT 1 FROM public.attempts WHERE exam_id=eid) THEN
   RAISE EXCEPTION 'Não alterar dificuldade nem pesos depois de tentativas registradas';
 END IF;
 IF EXISTS(SELECT 1 FROM public.questions q WHERE q.exam_id=eid AND q.active
   AND (q.position<1 OR q.position>40)) THEN
   RAISE EXCEPTION 'Posição de questão fora de 1 a 40';END IF;
 UPDATE public.questions q SET
   difficulty=CASE
     WHEN position IN (1,3,4,6,7,8,9,10,11,12,13,14,16,17,18,19,21,23,24,25,26,27,29,30,34,35,36,37) THEN 'facil'
     WHEN position IN (2,5,15,20,22,28,31,32,38,39) THEN 'media'
     WHEN position IN (33,40) THEN 'dificil'
   END,
   points=0.25
 WHERE q.exam_id=eid AND q.active AND q.type='objective';
 IF (SELECT count(*) FROM public.questions WHERE exam_id=eid AND active AND
   difficulty='facil')<>28 OR
   (SELECT count(*) FROM public.questions WHERE exam_id=eid AND active AND
   difficulty='media')<>10 OR
   (SELECT count(*) FROM public.questions WHERE exam_id=eid AND active AND
   difficulty='dificil')<>2 OR
   (SELECT coalesce(sum(points),0) FROM public.questions
     WHERE exam_id=eid AND active)<>10 THEN
     RAISE EXCEPTION 'Distribuição ou soma de pontuação inválida';END IF;
END;$exam$;

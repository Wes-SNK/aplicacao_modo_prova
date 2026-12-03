-- Migração 037 — regressão da pontuação 0-10, incluindo itens em branco.
BEGIN;
DO $test$
DECLARE s numeric;m numeric;n integer;
BEGIN
 SELECT count(*) INTO n FROM public.exam_question_annulments ann
 JOIN public.questions q ON q.id=ann.question_id
 WHERE ann.exam_id='f7000000-0000-4000-8000-000000000010';
 IF n<>3 THEN RAISE EXCEPTION 'Esperadas três anulações, encontrado %',n;END IF;
 -- 12 questões respondidas; 2 erradas anuladas, 1 anulada em branco, 10 acertos = 3.25.
 SELECT score,max_score INTO s,m
 FROM public._grade_attempt('f7000000-0000-4000-8000-000000000201');
 IF s<>3.25 OR m<>10 THEN
 RAISE EXCEPTION 'Crédito parcial incorreto, nota: % de % (esperado 3.25/10)',s,m; END IF;
 -- Sem respostas: três anuladas valem 0.75/10.
 SELECT score,max_score INTO s,m
 FROM public._grade_attempt('f7000000-0000-4000-8000-000000000202');
 IF s<>0.75 OR m<>10 THEN
 RAISE EXCEPTION 'Brancos não receberam crédito: % de %',s,m; END IF;
 -- Outra avaliação, sem anulações, conserva a regra anterior.
 SELECT score,max_score INTO s,m
 FROM public._grade_attempt('f7000000-0000-4000-8000-000000000203');
 IF s<>0 OR m<>10 THEN
 RAISE EXCEPTION 'Outra prova afetada pela anulação: % de %',s,m; END IF;
END;$test$;
UPDATE public.attempts
SET status='submitted',submitted_at=now(),submission_reason='student'
WHERE id IN ('f7000000-0000-4000-8000-000000000201',
             'f7000000-0000-4000-8000-000000000202');
DO $test$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM public.grade_history
 WHERE attempt_id IN ('f7000000-0000-4000-8000-000000000201',
                      'f7000000-0000-4000-8000-000000000202')
 AND max_score=10 AND score IN (3.25,0.75);
 IF n<>2 THEN RAISE EXCEPTION 'Histórico imutável não persistiu as notas anuladas';END IF;
 IF has_table_privilege('anon','public.exam_question_annulments','SELECT') OR
 has_table_privilege('authenticated','public.exam_question_annulments','SELECT')
 THEN RAISE EXCEPTION 'Anulações expostas pela API';END IF;
END;$test$;
ROLLBACK;

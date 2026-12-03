-- Teste 040: resultado numérico imediato após finalização, sem gabarito.
-- Dados fictícios e transação ROLLBACK no PostgreSQL isolado.
BEGIN;
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode)
VALUES('fa000000-0000-4000-8000-000000000010','ci-resultado-040','Prova CI resultado',true,120,3,'exam');
INSERT INTO public.students(id,name,class_group,active) VALUES
 ('fa000000-0000-4000-8000-000000000001','CI RESULTADO ALICE','CI RESULTADO 040',true),
 ('fa000000-0000-4000-8000-000000000002','CI RESULTADO BRUNO','CI RESULTADO 040',true);
INSERT INTO public.exam_supervision(exam_id,class_group,enabled,require_code)
VALUES('fa000000-0000-4000-8000-000000000010','CI RESULTADO 040',true,false);
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active,explanation)
VALUES('fa000000-0000-4000-8000-000000000020',
 'fa000000-0000-4000-8000-000000000010',
 1,'objective','Qual resposta?', '[{"key":"A","text":"Correta"},{"key":"B","text":"Incorreta"}]'::jsonb,
 'A',1,true,'Explicação privada até liberação');
SET LOCAL ROLE anon;
SELECT set_config('ci040.alice_lobby',
 (public.student_lobby_join('ci-resultado-040','CI RESULTADO ALICE')->>'lobby_token'),true);
SELECT set_config('ci040.bruno_lobby',
 (public.student_lobby_join('ci-resultado-040','CI RESULTADO BRUNO')->>'lobby_token'),true);
SET LOCAL ROLE postgres;
INSERT INTO public.attempts(id,exam_id,student_id,session_token,status,started_at)
VALUES('fa000000-0000-4000-8000-000000000030',
 'fa000000-0000-4000-8000-000000000010',
 'fa000000-0000-4000-8000-000000000001',
 'fa000000-0000-4000-8000-000000000040',
 'in_progress',now()-interval '10 minutes'),
('fa000000-0000-4000-8000-000000000031',
 'fa000000-0000-4000-8000-000000000010',
 'fa000000-0000-4000-8000-000000000002',
 'fa000000-0000-4000-8000-000000000041',
 'in_progress',now()-interval '10 minutes');
INSERT INTO public.answers(attempt_id,question_id,answer)
VALUES('fa000000-0000-4000-8000-000000000030',
 'fa000000-0000-4000-8000-000000000020','{"value":"B"}'::jsonb);
UPDATE public.attempts SET status='submitted',score=7.5,max_score=10,
 submitted_at=now(),submission_reason='submitted'
WHERE id='fa000000-0000-4000-8000-000000000030';

SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;q jsonb;denied boolean;
BEGIN
 r:=public.student_exam_review('fa000000-0000-4000-8000-000000000040',NULL);
 IF (r->>'score')::numeric<>7.5 OR (r->>'max_score')::numeric<>10 OR
   (r->>'percentage')::numeric<>75.0 OR r->>'review_released'<>'false'
 THEN RAISE EXCEPTION 'Resultado imediato incorreto: %',r; END IF;
 q:=r->'questions'->0;
 IF q->'answer'->>'value'<>'B' OR (q->>'correct_answer') IS NOT NULL OR
    (q->>'explanation') IS NOT NULL OR (q->>'is_correct') IS NOT NULL
 THEN RAISE EXCEPTION 'Gabarito exposto ou resposta perdida: %',q; END IF;
 r:=public.student_exam_review(NULL,current_setting('ci040.alice_lobby')::uuid);
 IF (r->>'score')::numeric<>7.5 OR (r->>'percentage')::numeric<>75
 THEN RAISE EXCEPTION 'Nota indisponível após voltar ao pátio';END IF;
 denied:=false;
 BEGIN
  PERFORM public.student_exam_review('fa000000-0000-4000-8000-000000000041',NULL);
 EXCEPTION WHEN OTHERS THEN denied:=true; END;
 IF NOT denied THEN RAISE EXCEPTION 'Tentativa em andamento recebeu resultado';END IF;
 denied:=false;
 BEGIN
  PERFORM public.student_exam_review(NULL,current_setting('ci040.bruno_lobby')::uuid);
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Aluno não finalizado recebeu resultado no pátio';END IF;
END;$test$;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb;
BEGIN
 r:=public.teacher_exam_review_release('ci-resultado-040');
 IF r->>'released'<>'true' THEN RAISE EXCEPTION 'Professor não conseguiu liberar correção';END IF;
END;$test$;
SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;
BEGIN
 r:=public.student_exam_review(NULL,current_setting('ci040.alice_lobby')::uuid);
 IF (r->>'score')::numeric<>7.5 OR r->>'review_released'<>'true' OR
    (r->'questions'->0->>'correct_answer')<>'A' OR
    (r->'questions'->0->>'explanation')<>'Explicação privada até liberação'
 THEN RAISE EXCEPTION 'Gabarito não foi liberado ao concluinte: %',r;END IF;
END;$test$;
SET LOCAL ROLE postgres;
DO $test$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.attempts WHERE
    id='fa000000-0000-4000-8000-000000000030'
    AND status='submitted' AND score=7.5 AND max_score=10)
 OR NOT EXISTS(SELECT 1 FROM public.grade_history WHERE
    attempt_id='fa000000-0000-4000-8000-000000000030' AND score=7.5)
 OR NOT EXISTS(SELECT 1 FROM public.attempts WHERE
    id='fa000000-0000-4000-8000-000000000031' AND status='in_progress')
 THEN RAISE EXCEPTION 'Consulta alterou notas/tentativas';END IF;
END;$test$;
ROLLBACK;

-- 042: valida gabarito automático SOMENTE após finalizar a própria tentativa.
-- Banco CI sintético; transação sem efeito persistente.
BEGIN;
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode)
VALUES('fb000000-0000-4000-8000-000000000010','ci-correcao-041','Prova CI Correção Livre',true,120,3,'exam');
INSERT INTO public.students(id,name,class_group,active) VALUES
 ('fb000000-0000-4000-8000-000000000001','CI 041 ALUNO A','CI 041',true),
 ('fb000000-0000-4000-8000-000000000002','CI 041 ALUNO B','CI 041',true);
INSERT INTO public.exam_supervision(exam_id,class_group,enabled,require_code)
VALUES('fb000000-0000-4000-8000-000000000010','CI 041',true,false);
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active,explanation)
VALUES('fb000000-0000-4000-8000-000000000020',
'fb000000-0000-4000-8000-000000000010',1,'objective','Questão CI 041',
'[{"key":"A","text":"Correta"},{"key":"B","text":"Errada"}]'::jsonb,'A',1,true,
'Justificativa disponível apenas após finalizar');
SET LOCAL ROLE anon;
SELECT set_config('ci041.lobby_a',
 (public.student_lobby_join('ci-correcao-041','CI 041 ALUNO A')->>'lobby_token'),true);
SELECT set_config('ci041.lobby_b',
 (public.student_lobby_join('ci-correcao-041','CI 041 ALUNO B')->>'lobby_token'),true);
SET LOCAL ROLE postgres;
INSERT INTO public.attempts(id,exam_id,student_id,session_token,status,started_at)
VALUES
('fb000000-0000-4000-8000-000000000030',
 'fb000000-0000-4000-8000-000000000010',
 'fb000000-0000-4000-8000-000000000001',
 'fb000000-0000-4000-8000-000000000040',
 'in_progress',now()-interval '2 minutes'),
('fb000000-0000-4000-8000-000000000031',
 'fb000000-0000-4000-8000-000000000010',
 'fb000000-0000-4000-8000-000000000002',
 'fb000000-0000-4000-8000-000000000041',
 'in_progress',now()-interval '2 minutes');
INSERT INTO public.answers(attempt_id,question_id,answer)
VALUES('fb000000-0000-4000-8000-000000000030',
'fb000000-0000-4000-8000-000000000020','{"value":"B"}'::jsonb);
UPDATE public.attempts SET status='submitted',score=7,max_score=10,
 submitted_at=now(),submission_reason='submitted'
WHERE id='fb000000-0000-4000-8000-000000000030';
SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;blocked boolean;
BEGIN
 -- Sem linha na tabela antiga: deve revelar automaticamente ao concluir.
 r:=public.student_exam_review('fb000000-0000-4000-8000-000000000040',NULL);
 IF r->>'review_released'<>'true' OR (r->>'score')::numeric<>7
 OR (r->'questions'->0->>'correct_answer')<>'A'
 OR (r->'questions'->0->>'explanation')<>'Justificativa disponível apenas após finalizar'
 OR (r->'questions'->0->>'is_correct')<>'false'
 THEN RAISE EXCEPTION 'Correção automática não foi exibida: %',r;END IF;
 r:=public.student_exam_review(NULL,current_setting('ci041.lobby_a')::uuid);
 IF r->>'review_released'<>'true' OR (r->'questions'->0->>'correct_answer')<>'A'
 THEN RAISE EXCEPTION 'Revisão pelo pátio não exibiu gabarito';END IF;
 blocked:=false;
 BEGIN PERFORM public.student_exam_review('fb000000-0000-4000-8000-000000000041',NULL);
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Tentativa ativa recebeu gabarito';END IF;
 blocked:=false;
 BEGIN PERFORM public.student_exam_review(NULL,current_setting('ci041.lobby_b')::uuid);
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Sala de aluno ativo recebeu gabarito';END IF;
END;$test$;
SET LOCAL ROLE postgres;
INSERT INTO public.exam_review_release(exam_id,released)
VALUES('fb000000-0000-4000-8000-000000000010',false);
SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;
BEGIN
 r:=public.student_exam_review('fb000000-0000-4000-8000-000000000040',NULL);
 IF r->>'review_released'<>'true' OR (r->'questions'->0->>'correct_answer')<>'A'
 THEN RAISE EXCEPTION 'Valor antigo released=false bloqueou correção';END IF;
END;$test$;
SET LOCAL ROLE postgres;
DO $test$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.attempts
   WHERE id='fb000000-0000-4000-8000-000000000030'
   AND status='submitted' AND score=7 AND max_score=10)
 OR NOT EXISTS(SELECT 1 FROM public.grade_history
   WHERE attempt_id='fb000000-0000-4000-8000-000000000030' AND score=7)
 OR NOT EXISTS(SELECT 1 FROM public.attempts
   WHERE id='fb000000-0000-4000-8000-000000000031' AND status='in_progress')
 THEN RAISE EXCEPTION 'Revisão alterou notas/tentativas/histórico';END IF;
END;$test$;
ROLLBACK;

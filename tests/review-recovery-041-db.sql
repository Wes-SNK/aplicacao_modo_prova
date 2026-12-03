-- 041: regressão isolada — acesso mediante aprovação humana.
-- Nenhuma alteração é mantida no banco de CI.
BEGIN;
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode)
VALUES('fb000000-0000-4000-8000-000000000010','ci-review-recovery-041','Prova de recuperação CI',true,120,3,'exam');
INSERT INTO public.students(id,name,class_group,active) VALUES
('fb000000-0000-4000-8000-000000000001','CI RECUPERACAO ALICE','CI 041',true),
('fb000000-0000-4000-8000-000000000002','CI RECUPERACAO BRUNO','CI 041',true);
INSERT INTO public.exam_supervision(exam_id,class_group,enabled,require_code)
VALUES('fb000000-0000-4000-8000-000000000010','CI 041',true,false);
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active,explanation)
VALUES('fb000000-0000-4000-8000-000000000021',
 'fb000000-0000-4000-8000-000000000010',1,'objective','Uma questão de controle',
 '[{"key":"A","text":"Correta"},{"key":"B","text":"Errada"}]'::jsonb,
 'A',1,true,'Justificativa da questão de controle');
INSERT INTO public.attempts(id,exam_id,student_id,session_token,status,started_at)
VALUES('fb000000-0000-4000-8000-000000000031',
 'fb000000-0000-4000-8000-000000000010',
 'fb000000-0000-4000-8000-000000000001',
 'fb000000-0000-4000-8000-000000000041',
 'in_progress',now()-interval '20 minutes'),
('fb000000-0000-4000-8000-000000000032',
 'fb000000-0000-4000-8000-000000000010',
 'fb000000-0000-4000-8000-000000000002',
 'fb000000-0000-4000-8000-000000000042',
 'in_progress',now()-interval '20 minutes');
INSERT INTO public.answers(attempt_id,question_id,answer)
VALUES('fb000000-0000-4000-8000-000000000031',
 'fb000000-0000-4000-8000-000000000021','{"value":"B"}'::jsonb);
UPDATE public.attempts SET status='submitted',score=7.5,max_score=10,
 submitted_at=now(),submission_reason='submitted'
WHERE id='fb000000-0000-4000-8000-000000000031';

SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;blocked boolean;
BEGIN
 r:=public.student_review_recovery_request('ci-review-recovery-041','CI RECUPERACAO ALICE');
 IF r->>'status'<>'pending' OR r->>'request_token' IS NULL
 OR r ? 'score' OR r ? 'student_id' OR r ? 'session_token'
 THEN RAISE EXCEPTION 'A solicitação retornou dados sensíveis: %',r;END IF;
 PERFORM set_config('ci041.approved_token',r->>'request_token',true);
 r:=public.student_review_recovery_status(current_setting('ci041.approved_token')::uuid);
 IF r->>'status'<>'pending' THEN RAISE EXCEPTION 'Status não é pendente';END IF;
 blocked:=false;
 BEGIN
   PERFORM public.student_review_recovery_access(current_setting('ci041.approved_token')::uuid);
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Permitiu ler nota antes da aprovação';END IF;
 blocked:=false;
 BEGIN
   PERFORM public.student_review_recovery_request('ci-review-recovery-041','CI RECUPERACAO BRUNO');
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Prova em andamento solicitou revisão';END IF;
 blocked:=false;
 BEGIN
   PERFORM public.student_review_recovery_request('ci-review-recovery-041','CI INEXISTENTE');
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Identidade inexistente obteve token';END IF;
 IF has_table_privilege('anon','public.exam_review_recovery_requests','SELECT')
 OR has_function_privilege('anon','public.teacher_review_recovery_decide(uuid,boolean)','EXECUTE')
 OR has_function_privilege('anon','public.teacher_review_recovery_list(text)','EXECUTE')
 THEN RAISE EXCEPTION 'Tabela/ações docentes expostas ao aluno';END IF;
END;$test$;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb;request_id uuid;
BEGIN
 r:=public.teacher_review_recovery_list('ci-review-recovery-041');
 IF (r->>'count')::integer<>1 THEN RAISE EXCEPTION 'Professor não viu o pedido';END IF;
 request_id:=(r->'requests'->0->>'id')::uuid;
 IF r->'requests'->0->>'student_name'<>'CI RECUPERACAO ALICE'
 THEN RAISE EXCEPTION 'Identificação do aluno incorreta';END IF;
 r:=public.teacher_review_recovery_decide(request_id,true);
 IF r->>'status'<>'approved' THEN RAISE EXCEPTION 'Professor não aprovou';END IF;
 r:=public.teacher_review_recovery_list('ci-review-recovery-041');
 IF (r->>'count')::integer<>0 THEN RAISE EXCEPTION 'Pedido aprovado continuou pendente';END IF;
END;$test$;
SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;blocked boolean;
BEGIN
 r:=public.student_review_recovery_status(current_setting('ci041.approved_token')::uuid);
 IF r->>'status'<>'approved' OR r ? 'score' THEN
   RAISE EXCEPTION 'Status expôs nota ou não confirmou autorização';END IF;
 r:=public.student_review_recovery_access(current_setting('ci041.approved_token')::uuid);
 IF r->>'status'<>'submitted' OR (r->>'score')::numeric<>7.5
 OR (r->>'max_score')::numeric<>10 OR r->>'review_released'<>'false'
 OR (r->'questions'->0->>'correct_answer') IS NOT NULL
 OR (r->'questions'->0->>'explanation') IS NOT NULL
 OR (r->'questions'->0->'answer'->>'value')<>'B'
 THEN RAISE EXCEPTION 'Revisão errada ou vazamento de gabarito: %',r;END IF;
 blocked:=false;
 BEGIN
   PERFORM public.student_review_recovery_access(gen_random_uuid());
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Token desconhecido acessou nota';END IF;
END;$test$;
SET LOCAL ROLE postgres;
UPDATE public.exam_review_recovery_requests
 SET expires_at=now()-interval '1 second'
 WHERE request_token=current_setting('ci041.approved_token')::uuid;
SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;blocked boolean:=false;
BEGIN
 r:=public.student_review_recovery_status(current_setting('ci041.approved_token')::uuid);
 IF r->>'status'<>'expired' THEN RAISE EXCEPTION 'Expiração não sinalizada';END IF;
 BEGIN
   PERFORM public.student_review_recovery_access(current_setting('ci041.approved_token')::uuid);
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Token expirado ainda acessa revisão';END IF;
END;$test$;
-- Pedido separado que o professor recusa.
SELECT set_config('ci041.denied_token',
 (public.student_review_recovery_request('ci-review-recovery-041','CI RECUPERACAO ALICE')->>'request_token'),true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE id uuid;
BEGIN
 SELECT (r->'requests'->0->>'id')::uuid INTO id
 FROM (SELECT public.teacher_review_recovery_list('ci-review-recovery-041') r) t;
 PERFORM public.teacher_review_recovery_decide(id,false);
END;$test$;
SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;blocked boolean:=false;
BEGIN
 r:=public.student_review_recovery_status(current_setting('ci041.denied_token')::uuid);
 IF r->>'status'<>'denied' THEN RAISE EXCEPTION 'Negação não foi informada';END IF;
 BEGIN
   PERFORM public.student_review_recovery_access(current_setting('ci041.denied_token')::uuid);
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Pedido negado conseguiu acessar revisão';END IF;
END;$test$;
SET LOCAL ROLE postgres;
DO $test$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.attempts
   WHERE id='fb000000-0000-4000-8000-000000000031'
     AND status='submitted' AND score=7.5 AND max_score=10)
 OR NOT EXISTS(SELECT 1 FROM public.attempts
   WHERE id='fb000000-0000-4000-8000-000000000032'
     AND status='in_progress')
 OR NOT EXISTS(SELECT 1 FROM public.answers
   WHERE attempt_id='fb000000-0000-4000-8000-000000000031'
     AND answer='{"value":"B"}'::jsonb)
 OR NOT EXISTS(SELECT 1 FROM public.grade_history
   WHERE attempt_id='fb000000-0000-4000-8000-000000000031' AND score=7.5)
 THEN RAISE EXCEPTION 'A recuperação alterou notas/tentativas/respostas';END IF;
END;$test$;
ROLLBACK;

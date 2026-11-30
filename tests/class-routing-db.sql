-- Teste transacional dos vínculos de turma, troca segura e link do estudante.
-- TODOS os dados CI serão revertidos com ROLLBACK.
BEGIN;
INSERT INTO public.students(id,name,class_group,active) VALUES
('f3000000-0000-4000-8000-000000000001','ESTUDANTE CI CLASSE','CI TURMA 1',true),
('f3000000-0000-4000-8000-000000000002','ESTUDANTE CI SEGUNDO','CI TURMA 2',true);
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode) VALUES
('f3000000-0000-4000-8000-000000000003','ci-exam-one','CI Exame Um',true,60,3,'exam'),
('f3000000-0000-4000-8000-000000000004','ci-exam-two','CI Exame Dois',true,60,3,'simulation');
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb; caught boolean:=false;
BEGIN
 r:=public.teacher_class_set_exam('CI TURMA 1','ci-exam-one');
 IF r->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Primeiro vínculo falhou';END IF;
 r:=public.student_class_entry('CI TURMA 1');
 IF r->>'exam_slug' IS DISTINCT FROM 'ci-exam-one' THEN RAISE EXCEPTION 'Link inicial incorreto';END IF;
 r:=public.student_lobby_join('ci-exam-one','ESTUDANTE CI CLASSE');
 IF r->>'supervised' IS DISTINCT FROM 'true' OR r->>'lobby_token' IS NULL
 THEN RAISE EXCEPTION 'Entrada pelo vínculo inicial falhou';END IF;
 BEGIN
  PERFORM public.teacher_class_set_exam('CI TURMA 2','ci-exam-one');
 EXCEPTION WHEN OTHERS THEN caught:=true;END;
 IF NOT caught THEN RAISE EXCEPTION 'Uma prova ficou vinculada a duas turmas';END IF;
 caught:=false;
 BEGIN
  PERFORM public.teacher_class_set_exam('CI TURMA 1','ci-exam-two');
 EXCEPTION WHEN OTHERS THEN caught:=true;END;
 IF NOT caught THEN RAISE EXCEPTION 'Mudança permitida com aluno na sala';END IF;
END;$test$;
SET LOCAL ROLE postgres;
UPDATE public.exam_lobby SET last_seen_at=now()-interval '2 minutes'
WHERE exam_id='f3000000-0000-4000-8000-000000000003';
INSERT INTO public.exam_lobby(exam_id,student_id,lobby_token,lobby_allowed,authorized)
VALUES('f3000000-0000-4000-8000-000000000004',
 'f3000000-0000-4000-8000-000000000001',
 'f3000000-0000-4000-8000-000000000005',true,true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE r jsonb;caught boolean:=false;
BEGIN
 r:=public.teacher_class_set_exam('CI TURMA 1','ci-exam-two');
 IF r->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Troca falhou';END IF;
 r:=public.student_class_entry('CI TURMA 1');
 IF r->>'exam_slug' IS DISTINCT FROM 'ci-exam-two' THEN RAISE EXCEPTION 'Link não acompanhou a troca';END IF;
 r:=public.student_lobby_state('f3000000-0000-4000-8000-000000000005');
 IF r->>'authorized' IS DISTINCT FROM 'false'
 THEN RAISE EXCEPTION 'Autorização anterior reaproveitada';END IF;
 r:=public.student_lobby_join('ci-exam-one','ESTUDANTE CI CLASSE');
 IF r->>'supervised' IS DISTINCT FROM 'false'
 THEN RAISE EXCEPTION 'Avaliação anterior continua com sala habilitada';END IF;
 r:=public.teacher_class_overview();
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'classes') x
    WHERE x->>'class_group'='CI TURMA 1' AND x->>'exam_slug'='ci-exam-two')
 THEN RAISE EXCEPTION 'Painel não apresenta a nova avaliação';END IF;
END;$test$;
SET LOCAL ROLE postgres;
INSERT INTO public.attempts(id,exam_id,student_id,status,started_at)
VALUES('f3000000-0000-4000-8000-000000000006',
'f3000000-0000-4000-8000-000000000004',
'f3000000-0000-4000-8000-000000000001','in_progress',now());
SET LOCAL ROLE authenticated;
DO $test$
DECLARE blocked boolean:=false;
BEGIN
 BEGIN
   PERFORM public.teacher_class_set_exam('CI TURMA 1','ci-exam-one');
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Troca permitida com prova em andamento';END IF;
END;$test$;
SET LOCAL ROLE postgres;
ROLLBACK;
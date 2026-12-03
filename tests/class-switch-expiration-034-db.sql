-- Integração 034: troca confirmada, aluno apenas preparado e encerramento.
-- Executar somente após 034 em Postgres de testes. ROLLBACK preserva a base.
BEGIN;
INSERT INTO public.students(id,name,class_group,active) VALUES
('f5000000-0000-4000-8000-000000000001','CI 034 ALUNO TRANSFERIDO','CI 034 TURMA A',true),
('f5000000-0000-4000-8000-000000000002','CI 034 ALUNO A','CI 034 TURMA A',true),
('f5000000-0000-4000-8000-000000000003','CI 034 ALUNO B','CI 034 TURMA B',true);
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode) VALUES
('f5000000-0000-4000-8000-000000000004','ci-034-old','CI 034 Antiga',true,1,3,'exam'),
('f5000000-0000-4000-8000-000000000005','ci-034-new','CI 034 Nova',true,60,3,'exam'),
('f5000000-0000-4000-8000-000000000006','ci-034-b','CI 034 B',true,60,3,'simulation');
INSERT INTO public.class_current_exam(class_group,exam_id) VALUES
('CI 034 TURMA A','f5000000-0000-4000-8000-000000000004'),
('CI 034 TURMA B','f5000000-0000-4000-8000-000000000006');
INSERT INTO public.exam_supervision(exam_id,class_group,enabled,require_code) VALUES
('f5000000-0000-4000-8000-000000000004','CI 034 TURMA A',true,false),
('f5000000-0000-4000-8000-000000000006','CI 034 TURMA B',true,false);
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active)
VALUES('f5000000-0000-4000-8000-000000000007',
'f5000000-0000-4000-8000-000000000004',1,'objective','Questão do prazo',
'[{"key":"A","text":"Certa"},{"key":"B","text":"Errada"},{"key":"C","text":"Outra"},{"key":"D","text":"Outra"}]'::jsonb,'A',1,true);
INSERT INTO public.attempts(id,exam_id,student_id,status,started_at) VALUES
('f5000000-0000-4000-8000-000000000008','f5000000-0000-4000-8000-000000000004',
 'f5000000-0000-4000-8000-000000000001','ready',NULL),
('f5000000-0000-4000-8000-000000000009','f5000000-0000-4000-8000-000000000004',
 'f5000000-0000-4000-8000-000000000002','in_progress',now()-interval '3 minutes'),
('f5000000-0000-4000-8000-000000000010','f5000000-0000-4000-8000-000000000006',
 'f5000000-0000-4000-8000-000000000003','in_progress',now());
INSERT INTO public.answers(attempt_id,question_id,answer) VALUES
('f5000000-0000-4000-8000-000000000009','f5000000-0000-4000-8000-000000000007',
 '{"value":"A"}'::jsonb);

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb; blocked boolean:=false;
BEGIN
 r:=public.teacher_student_save_with_classes('f5000000-0000-4000-8000-000000000001',
  'CI 034 ALUNO TRANSFERIDO','CI 034 TURMA B','{}'::text[],false);
 IF r->>'ok' <> 'true' THEN RAISE EXCEPTION 'Transferência ready falhou';END IF;
 -- Autenticado não lê tabelas diretamente: consultar apenas RPCs autorizadas.
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.teacher_students_list()) x
   WHERE x->>'name'='CI 034 ALUNO TRANSFERIDO'
     AND x->>'class_group'='CI 034 TURMA B')
 THEN RAISE EXCEPTION 'Turma principal não mudou';END IF;
 BEGIN
   PERFORM public.teacher_class_set_exam('CI 034 TURMA A','ci-034-new',false);
 EXCEPTION WHEN OTHERS THEN
   IF SQLERRM NOT LIKE 'CONFIRMACAO_TROCA_COM_TENTATIVAS:%' THEN RAISE;END IF;
   blocked:=true;
 END;
 IF NOT blocked THEN RAISE EXCEPTION 'Troca sem confirmação foi aceita';END IF;
 r:=public.teacher_class_set_exam('CI 034 TURMA A','ci-034-new',true);
 IF r->>'ok'<>'true' OR (r->>'pending_attempts')::integer<>2
 THEN RAISE EXCEPTION 'Troca confirmada falhou ou não informou tentativas';END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.teacher_class_overview()->'classes') c
   WHERE c->>'class_group'='CI 034 TURMA A' AND c->>'exam_slug'='ci-034-new')
 THEN RAISE EXCEPTION 'Avaliação atual não mudou';END IF;
 -- A turma precisa conseguir reutilizar sua própria avaliação anterior,
 -- ainda que o aluno de teste tenha sido transferido para outra turma.
 r:=public.teacher_class_set_exam('CI 034 TURMA A','ci-034-old',true);
 IF r->>'exam_slug'<>'ci-034-old'
 THEN RAISE EXCEPTION 'Transferência bloqueou reutilização da própria avaliação';END IF;
 IF has_function_privilege('anon','public.teacher_class_set_exam(text,text,boolean)','EXECUTE')
 THEN RAISE EXCEPTION 'Aluno ganhou autorização para trocar avaliação';END IF;
END;$test$;

SET LOCAL ROLE postgres;
DO $test$
DECLARE n integer;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.attempts
    WHERE id='f5000000-0000-4000-8000-000000000008' AND status='ready')
 THEN RAISE EXCEPTION 'Tentativa preparada foi removida';END IF;
 n:=public._finalize_expired_attempts();
 IF n<>1 THEN RAISE EXCEPTION 'Deveria finalizar exatamente uma tentativa, obtido %',n;END IF;
 IF NOT EXISTS(SELECT 1 FROM public.attempts a
   WHERE a.id='f5000000-0000-4000-8000-000000000009'
   AND a.status='auto_submitted' AND a.submission_reason='time_expired'
   AND a.score=10 AND a.max_score=10
   AND a.submitted_at=a.started_at + interval '1 minute')
 THEN RAISE EXCEPTION 'Expiração, nota 0-10 ou horário final incorretos';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.grade_history
   WHERE attempt_id='f5000000-0000-4000-8000-000000000009'
   AND status='auto_submitted' AND score=10)
 THEN RAISE EXCEPTION 'Histórico permanente não recebeu finalização por tempo';END IF;
 IF EXISTS(SELECT 1 FROM public.attempts
   WHERE id='f5000000-0000-4000-8000-000000000010' AND status<>'in_progress')
 THEN RAISE EXCEPTION 'Tentativa dentro do prazo foi encerrada';END IF;
 n:=public._finalize_expired_attempts();
 IF n<>0 THEN RAISE EXCEPTION 'Expiração não foi idempotente';END IF;
 IF has_function_privilege('anon','public._finalize_expired_attempts()','EXECUTE')
 THEN RAISE EXCEPTION 'Rotina interna está exposta ao aluno';END IF;
END;$test$;
ROLLBACK;

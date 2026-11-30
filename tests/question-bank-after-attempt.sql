-- Integração reversível de adição de questões do banco e montagem automática.
-- Não altera registros reais: INSERTs e RPCs estão dentro de BEGIN/ROLLBACK.
BEGIN;
INSERT INTO public.question_bank(id,subject,stem,options,correct_answer,points,source_label,fingerprint,difficulty)
VALUES ('f2000000-0000-4000-8000-000000000006',
  'Lógica de Programação','Questão fictícia para teste isolado',
  '[{"key":"A","text":"Alternativa A"},{"key":"B","text":"Alternativa B"},{"key":"C","text":"Alternativa C"},{"key":"D","text":"Alternativa D"}]'::jsonb,
  'A',1,'Teste transacional de CI',
  'ci-question-bank-after-attempt-20261130','facil');
CREATE TEMP TABLE ci_bank_source AS
SELECT id,subject,difficulty FROM public.question_bank
WHERE id='f2000000-0000-4000-8000-000000000006';
GRANT SELECT ON ci_bank_source TO authenticated;
DO $test$
BEGIN
 IF (SELECT count(*) FROM ci_bank_source)<>1
 THEN RAISE EXCEPTION 'Banco não possui questão classificada válida para CI'; END IF;
END;$test$;
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode)
VALUES
('f2000000-0000-4000-8000-000000000001','ci-bank-add',
 'Avaliação fictícia banco',false,60,3,'exam'),
('f2000000-0000-4000-8000-000000000002','ci-auto-fill',
 'Avaliação fictícia distribuição',false,60,3,'exam');
INSERT INTO public.exam_presets(exam_id,created_by) VALUES
('f2000000-0000-4000-8000-000000000001','99999999-9999-4999-8999-999999999999'),
('f2000000-0000-4000-8000-000000000002','99999999-9999-4999-8999-999999999999');
INSERT INTO public.students(id,name,class_group,active) VALUES
('f2000000-0000-4000-8000-000000000003','Aluno Teste Questões','TURMA CI',true);
INSERT INTO public.attempts(id,exam_id,student_id,status) VALUES
('f2000000-0000-4000-8000-000000000004',
'f2000000-0000-4000-8000-000000000001',
'f2000000-0000-4000-8000-000000000003','ready'),
('f2000000-0000-4000-8000-000000000005',
'f2000000-0000-4000-8000-000000000002',
'f2000000-0000-4000-8000-000000000003','ready');
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb;source_rec record;plan jsonb;
BEGIN
 SELECT * INTO source_rec FROM ci_bank_source;
 r:=public.teacher_bank_add_to_exam('ci-bank-add',source_rec.id);
 IF r->>'ok' IS DISTINCT FROM 'true'
 THEN RAISE EXCEPTION 'Inclusão do banco não confirmada';END IF;
 r:=public.teacher_questions('ci-bank-add');
 IF r->>'locked' IS DISTINCT FROM 'true'
    OR jsonb_array_length(r->'questions')<>1
 THEN RAISE EXCEPTION 'Não incluiu questão após tentativa';END IF;
 plan:=jsonb_build_array(jsonb_build_object(
  'subject',source_rec.subject,
  'facil',CASE WHEN source_rec.difficulty='facil' THEN 1 ELSE 0 END,
  'media',CASE WHEN source_rec.difficulty='media' THEN 1 ELSE 0 END,
  'dificil',CASE WHEN source_rec.difficulty='dificil' THEN 1 ELSE 0 END
 ));
 r:=public.teacher_preset_autofill('ci-auto-fill',plan);
 IF r->>'ok' IS DISTINCT FROM 'true' OR (r->>'question_count')::integer<>1
 THEN RAISE EXCEPTION 'Montagem com tentativa não foi confirmada';END IF;
 r:=public.teacher_questions('ci-auto-fill');
 IF r->>'locked' IS DISTINCT FROM 'true'
    OR jsonb_array_length(r->'questions')<>1
 THEN RAISE EXCEPTION 'Montagem não criou questão esperada';END IF;
END;$test$;
SET LOCAL ROLE postgres;
ROLLBACK;
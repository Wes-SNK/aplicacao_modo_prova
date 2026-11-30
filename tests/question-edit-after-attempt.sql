-- Integração: edição de questões com tentativa existente; ROLLBACK remove todos os dados fictícios.
BEGIN;
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode)
VALUES ('f1000000-0000-4000-8000-000000000001','ci-edicao-alerta',
  'Avaliação fictícia de edição',false,60,3,'exam');
INSERT INTO public.students(id,name,class_group,active) VALUES
 ('f1000000-0000-4000-8000-000000000002','Aluno CI Edição','TURMA CI',true);
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active)
VALUES
 ('f1000000-0000-4000-8000-000000000003',
 'f1000000-0000-4000-8000-000000000001',1,'objective','Questão original um',
 '[{"key":"A","text":"Alternativa A"},{"key":"B","text":"Alternativa B"},{"key":"C","text":"Alternativa C"},{"key":"D","text":"Alternativa D"}]'::jsonb,'A',1,true),
 ('f1000000-0000-4000-8000-000000000004',
 'f1000000-0000-4000-8000-000000000001',2,'objective','Questão original dois',
 '[{"key":"A","text":"Alternativa A"},{"key":"B","text":"Alternativa B"},{"key":"C","text":"Alternativa C"},{"key":"D","text":"Alternativa D"}]'::jsonb,'C',1,true);
INSERT INTO public.attempts(id,exam_id,student_id,status,started_at)
VALUES ('f1000000-0000-4000-8000-000000000005',
 'f1000000-0000-4000-8000-000000000001',
 'f1000000-0000-4000-8000-000000000002','in_progress',now());
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb;
BEGIN
 r:=public.teacher_questions('ci-edicao-alerta');
 IF r->>'locked' IS DISTINCT FROM 'true' THEN
   RAISE EXCEPTION 'A API deixou de indicar que há tentativas registradas';
 END IF;
 -- Atualizar o gabarito mesmo havendo tentativa em andamento.
 PERFORM public.teacher_save_question_v3('ci-edicao-alerta',
  'f1000000-0000-4000-8000-000000000003','objective',
  'Questão original um revisada',
  '[{"key":"A","text":"Alternativa A"},{"key":"B","text":"Alternativa B"},{"key":"C","text":"Alternativa C"},{"key":"D","text":"Alternativa D"}]'::jsonb,
  'B',2,true,'Justificativa de teste','media');
 IF NOT EXISTS(SELECT 1 FROM public.questions
   WHERE id='f1000000-0000-4000-8000-000000000003'
     AND correct_answer='B' AND points=2 AND difficulty='media')
 THEN RAISE EXCEPTION 'Edição não foi persistida'; END IF;
 -- Nova questão, igualmente permitida.
 PERFORM public.teacher_save_question_v3('ci-edicao-alerta',NULL::uuid,
  'objective','Questão nova após a tentativa',
  '[{"key":"A","text":"Alternativa A"},{"key":"B","text":"Alternativa B"},{"key":"C","text":"Alternativa C"},{"key":"D","text":"Alternativa D"}]'::jsonb,
  'A',1,true,NULL::text,'facil');
 IF (SELECT count(*) FROM public.questions
   WHERE exam_id='f1000000-0000-4000-8000-000000000001')<>3
 THEN RAISE EXCEPTION 'Criação com tentativa não foi permitida'; END IF;
 -- Reordenar a segunda questão e excluir a original.
 PERFORM public.teacher_move_question('f1000000-0000-4000-8000-000000000004',-1);
 IF NOT EXISTS(SELECT 1 FROM public.questions
   WHERE id='f1000000-0000-4000-8000-000000000004' AND position=1)
 THEN RAISE EXCEPTION 'Reordenação não foi aplicada'; END IF;
 PERFORM public.teacher_delete_question('f1000000-0000-4000-8000-000000000003');
 IF EXISTS(SELECT 1 FROM public.questions
   WHERE id='f1000000-0000-4000-8000-000000000003')
 THEN RAISE EXCEPTION 'Exclusão não foi aplicada'; END IF;
 IF (SELECT count(*) FROM public.questions
   WHERE exam_id='f1000000-0000-4000-8000-000000000001')<>2
 THEN RAISE EXCEPTION 'Número inesperado de questões após a exclusão'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.attempts
   WHERE id='f1000000-0000-4000-8000-000000000005')
 THEN RAISE EXCEPTION 'Tentativa foi excluída indevidamente'; END IF;
END;$test$;
-- O aluno anônimo continua impedido de modificar questões.
SET LOCAL ROLE anon;
SELECT set_config('request.jwt.claim.sub','',true);
DO $test$
DECLARE denied boolean:=false;
BEGIN
 BEGIN
  PERFORM public.teacher_delete_question('f1000000-0000-4000-8000-000000000004');
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Aluno anônimo conseguiu excluir questão';END IF;
END;$test$;
SET LOCAL ROLE postgres;
ROLLBACK;
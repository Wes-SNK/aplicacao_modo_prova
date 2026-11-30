-- Integração de múltiplas turmas; todos os dados fictícios revertidos com ROLLBACK.
BEGIN;
INSERT INTO public.students(id,name,class_group,active) VALUES
 ('f4000000-0000-4000-8000-000000000001','ALUNO CI MULTITURMA','CI TURMA A',true),
 ('f4000000-0000-4000-8000-000000000002','ALUNO CI SEGUNDO','CI TURMA B',true);
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode) VALUES
 ('f4000000-0000-4000-8000-000000000003','ci-multi-a','Prova A',true,60,3,'exam'),
 ('f4000000-0000-4000-8000-000000000004','ci-multi-b','Prova B',true,60,3,'exam');
INSERT INTO public.exam_supervision(exam_id,class_group,enabled,require_code) VALUES
 ('f4000000-0000-4000-8000-000000000003','CI TURMA A',true,false),
 ('f4000000-0000-4000-8000-000000000004','CI TURMA B',true,false);
INSERT INTO public.class_current_exam(class_group,exam_id) VALUES
 ('CI TURMA A','f4000000-0000-4000-8000-000000000003'),
 ('CI TURMA B','f4000000-0000-4000-8000-000000000004');
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active)
VALUES('f4000000-0000-4000-8000-000000000005',
 'f4000000-0000-4000-8000-000000000004',1,'objective','Questão B de CI',
 '[{"key":"A","text":"Resposta A"},{"key":"B","text":"Resposta B"},{"key":"C","text":"Resposta C"},{"key":"D","text":"Resposta D"}]'::jsonb,'A',2,true);

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE denied boolean:=false; r jsonb;
BEGIN
 BEGIN
   PERFORM public.teacher_student_save_with_classes(
     'f4000000-0000-4000-8000-000000000001',
     'ALUNO CI MULTITURMA','CI TURMA A',ARRAY['CI TURMA B'],false);
 EXCEPTION WHEN OTHERS THEN denied:=true; END;
 IF NOT denied THEN RAISE EXCEPTION 'Vínculo excepcional sem confirmação foi autorizado';END IF;
 denied:=false;
 BEGIN
   PERFORM public.teacher_student_save_with_classes(
     'f4000000-0000-4000-8000-000000000001',
     'ALUNO CI MULTITURMA','CI TURMA A',ARRAY['CI TURMA INEXISTENTE'],true);
 EXCEPTION WHEN OTHERS THEN denied:=true; END;
 IF NOT denied THEN RAISE EXCEPTION 'Turma inexistente foi aceita';END IF;
 r:=public.teacher_student_save_with_classes(
   'f4000000-0000-4000-8000-000000000001',
   'ALUNO CI MULTITURMA','CI TURMA A',ARRAY['CI TURMA B'],true);
 IF r->>'ok' IS DISTINCT FROM 'true'
   OR jsonb_array_length(r->'extra_classes')<>1 THEN
   RAISE EXCEPTION 'Vínculo adicional não foi salvo';END IF;
 r:=public.teacher_students_list();
 IF (SELECT count(*) FROM jsonb_array_elements(r) x WHERE x->>'name'='ALUNO CI MULTITURMA')<>1
 THEN RAISE EXCEPTION 'O aluno foi duplicado no cadastro';END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r) x
   WHERE x->>'name'='ALUNO CI MULTITURMA'
   AND x->>'class_group'='CI TURMA A'
   AND x->'extra_classes' @> '["CI TURMA B"]'::jsonb)
 THEN RAISE EXCEPTION 'Turma principal ou adicional incorreta';END IF;
 r:=public.teacher_class_options();
 IF NOT (r @> '["CI TURMA A","CI TURMA B"]'::jsonb)
 THEN RAISE EXCEPTION 'Caixa de turmas não inclui as duas turmas';END IF;
 r:=public.teacher_class_overview();
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'classes') x
   WHERE x->>'class_group'='CI TURMA B' AND (x->>'student_count')::int=2)
 THEN RAISE EXCEPTION 'Contagem da turma B não inclui aluno adicional';END IF;
 r:=public.teacher_supervision_roster_by_class('ci-multi-b','CI TURMA B');
 IF (r->>'enabled')::boolean IS DISTINCT FROM true THEN
   RAISE EXCEPTION 'Sala B não está habilitada';END IF;
 IF jsonb_array_length(r->'students')<>2 OR NOT EXISTS(
   SELECT 1 FROM jsonb_array_elements(r->'students') x
   WHERE x->>'name'='ALUNO CI MULTITURMA'
     AND x->>'class_group'='CI TURMA B')
 THEN RAISE EXCEPTION 'Monitoramento não incluiu o aluno adicional';END IF;
 r:=public.teacher_lobby_chat_read('ci-multi-b',0);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'students') x
   WHERE x->>'name'='ALUNO CI MULTITURMA') THEN
   RAISE EXCEPTION 'Chat não incluiu o aluno da segunda turma';END IF;
END;$test$;

SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;
BEGIN
 r:=public.student_lobby_join('ci-multi-b','ALUNO CI MULTITURMA');
 IF r->>'supervised' IS DISTINCT FROM 'true' OR r->>'lobby_token' IS NULL
 THEN RAISE EXCEPTION 'Aluno não conseguiu acessar a sala da segunda turma';END IF;
 r:=public.student_lobby_join('ci-multi-a','ALUNO CI MULTITURMA');
 IF r->>'supervised' IS DISTINCT FROM 'true' THEN
 RAISE EXCEPTION 'Aluno perdeu acesso à turma principal';END IF;
 IF has_table_privilege('anon','public.student_class_memberships','SELECT')
 THEN RAISE EXCEPTION 'Alunos ganharam leitura direta dos vínculos';END IF;
END;$test$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb;denied boolean:=false;
BEGIN
 r:=public.teacher_supervision_authorize('ci-multi-b',
   'f4000000-0000-4000-8000-000000000001',true);
 IF (r->>'authorized')::boolean IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Professor não conseguiu liberar aluno da segunda turma';END IF;
END;$test$;

SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb; v_token uuid;
BEGIN
 r:=public.student_lobby_join('ci-multi-b','ALUNO CI MULTITURMA');
 v_token:=(r->>'lobby_token')::uuid;
 r:=public.student_lobby_enter(v_token,'CI');
 IF r->>'supervised' IS DISTINCT FROM 'true' OR r->>'session_token' IS NULL
 THEN RAISE EXCEPTION 'Aluno não conseguiu iniciar prova pela segunda turma';END IF;
END;$test$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE denied boolean:=false;
BEGIN
 BEGIN
  PERFORM public.teacher_student_save_with_classes(
    'f4000000-0000-4000-8000-000000000001',
    'ALUNO CI MULTITURMA','CI TURMA A','{}'::text[],true);
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Vínculo removido durante tentativa preparada';END IF;
END;$test$;

SET LOCAL ROLE postgres;
UPDATE public.attempts SET status='in_progress',started_at=now()
WHERE exam_id='f4000000-0000-4000-8000-000000000004'
 AND student_id='f4000000-0000-4000-8000-000000000001';
-- A fixture captura o token enquanto opera como administrador do teste.
-- Não conceder SELECT em attempts para o aluno anônimo.
SELECT set_config('ci.test_session_token',session_token::text,true)
FROM public.attempts
WHERE exam_id='f4000000-0000-4000-8000-000000000004'
 AND student_id='f4000000-0000-4000-8000-000000000001';
SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;tok uuid;
BEGIN
 tok:=current_setting('ci.test_session_token')::uuid;
 PERFORM public.save_answer(tok,'f4000000-0000-4000-8000-000000000005','{"value":"A"}'::jsonb);
 r:=public.submit_attempt(tok,'submitted');
 IF (r->>'score')::numeric<>2 THEN
  RAISE EXCEPTION 'Nota incorreta em segunda turma';END IF;
END;$test$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb;
BEGIN
 r:=public.teacher_dashboard('ci-multi-b');
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'attempts') x
 WHERE x->>'student_name'='ALUNO CI MULTITURMA'
 AND x->>'class_group'='CI TURMA B')
 THEN RAISE EXCEPTION 'Painel de notas usou turma principal na prova B';END IF;
END;$test$;

SET LOCAL ROLE postgres;
DO $test$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.grade_history
 WHERE student_id='f4000000-0000-4000-8000-000000000001'
 AND class_group='CI TURMA B' AND score=2)
 THEN RAISE EXCEPTION 'Histórico não preservou a turma efetiva da prova';END IF;
 UPDATE public.exam_lobby SET last_seen_at=now()-interval '2 minutes'
 WHERE student_id='f4000000-0000-4000-8000-000000000001';
END;$test$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb;denied boolean:=false;
BEGIN
 BEGIN
  PERFORM public.teacher_student_save_with_classes(
    'f4000000-0000-4000-8000-000000000001',
    'ALUNO CI MULTITURMA','CI TURMA A','{}'::text[],false);
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Remoção de vínculo sem confirmação permitida';END IF;
 r:=public.teacher_student_save_with_classes(
   'f4000000-0000-4000-8000-000000000001',
   'ALUNO CI MULTITURMA','CI TURMA A','{}'::text[],true);
 IF (r->>'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Remoção confirmada falhou';END IF;
 r:=public.teacher_students_list();
 IF (SELECT count(*) FROM jsonb_array_elements(r) x
 WHERE x->>'name'='ALUNO CI MULTITURMA')<>1
 THEN RAISE EXCEPTION 'Aluno duplicado após remoção';END IF;
 BEGIN
  PERFORM public.student_lobby_join('ci-multi-b','ALUNO CI MULTITURMA');
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Turma adicional removida ainda aceita aluno';END IF;
END;$test$;
SET LOCAL ROLE postgres;
ROLLBACK;
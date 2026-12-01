-- Teste transacional: nomes, chat, retorno após finalização, sem reabrir a prova.
BEGIN;
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode)
 VALUES('f6000000-0000-4000-8000-000000000001','ci-retorno-sala','Sala após finalização',true,60,3,'simulation');
INSERT INTO public.students(id,name,class_group,active) VALUES
 ('f6000000-0000-4000-8000-000000000002','Alice Teste Retorno','CI POS PROVA',true),
 ('f6000000-0000-4000-8000-000000000003','Bruno Teste Retorno','CI POS PROVA',true);
INSERT INTO public.exam_supervision(exam_id,class_group,enabled,require_code) VALUES
 ('f6000000-0000-4000-8000-000000000001','CI POS PROVA',true,false);
INSERT INTO public.lobby_chat_settings(exam_id,enabled,peer_messages) VALUES
 ('f6000000-0000-4000-8000-000000000001',true,true);
SET LOCAL ROLE anon;
SELECT set_config('ci.alice_lobby',(public.student_lobby_join('ci-retorno-sala','Alice Teste Retorno')->>'lobby_token'),true);
SELECT set_config('ci.bruno_lobby',(public.student_lobby_join('ci-retorno-sala','Bruno Teste Retorno')->>'lobby_token'),true);
DO $test$
DECLARE data jsonb;
BEGIN
 data:=public.student_lobby_state(current_setting('ci.alice_lobby')::uuid);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(data->'peers') p
  WHERE p->>'first_name'='Bruno') THEN
  RAISE EXCEPTION 'Primeiro nome ausente no pátio';END IF;
 data:=public.student_lobby_chat_read(current_setting('ci.alice_lobby')::uuid,0);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(data->'peers') p
  WHERE p->>'handle'='Bruno') THEN
  RAISE EXCEPTION 'Primeiro nome ausente na conversa';END IF;
END;$test$;
SET LOCAL ROLE postgres;
INSERT INTO public.attempts(id,exam_id,student_id,status,started_at)
VALUES('f6000000-0000-4000-8000-000000000004',
'f6000000-0000-4000-8000-000000000001',
'f6000000-0000-4000-8000-000000000002','in_progress',now());
SET LOCAL ROLE anon;
DO $test$
DECLARE denied boolean:=false;tok uuid;
BEGIN
 tok:=current_setting('ci.alice_lobby')::uuid;
 BEGIN PERFORM public.student_lobby_return(tok);
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Retorno permitido com prova em andamento';END IF;
 denied:=false;
 BEGIN PERFORM public.student_lobby_chat_read(tok,0);
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Chat permitido durante a prova';END IF;
END;$test$;
SET LOCAL ROLE postgres;
UPDATE public.attempts SET status='submitted',score=8,max_score=10,
  submitted_at=now(),submission_reason='submitted'
 WHERE id='f6000000-0000-4000-8000-000000000004';
SET LOCAL ROLE anon;
DO $test$
DECLARE data jsonb;tok uuid;denied boolean:=false;
BEGIN
 tok:=current_setting('ci.alice_lobby')::uuid;
 data:=public.student_lobby_return(tok);
 IF (data->>'finished') IS DISTINCT FROM 'true' THEN
  RAISE EXCEPTION 'Retorno não autorizado após nota finalizada';END IF;
 data:=public.student_lobby_state(tok);
 IF (data->>'finished') IS DISTINCT FROM 'true' THEN
  RAISE EXCEPTION 'Sala não identificou prova concluída';END IF;
 data:=public.student_lobby_chat_read(tok,0);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(data->'peers') p
  WHERE p->>'handle'='Bruno') THEN
  RAISE EXCEPTION 'Chat pós-prova indisponível';END IF;
 PERFORM public.student_lobby_chat_send(tok,'Terminei!','teacher');
 BEGIN PERFORM public.student_lobby_enter(tok,'CI');
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Prova finalizada foi reaberta';END IF;
END;$test$;
SET LOCAL ROLE postgres;
DO $test$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.grade_history h
  WHERE h.attempt_id='f6000000-0000-4000-8000-000000000004'
   AND h.score=8 AND h.max_score=10)
 THEN RAISE EXCEPTION 'Histórico não guardou a nota concluída';END IF;
END;$test$;
ROLLBACK;

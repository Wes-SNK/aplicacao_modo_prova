-- Testes 039 em PostgreSQL isolado: revisão pós-prova sem vazamento de gabarito.
BEGIN;
INSERT INTO public.exams(id,slug,title,is_active,duration_minutes,max_occurrences,assessment_mode)
VALUES('f9000000-0000-4000-8000-000000000010','ci-revisao-039','Prova de revisão CI',true,120,3,'exam');
INSERT INTO public.students(id,name,class_group,active) VALUES
('f9000000-0000-4000-8000-000000000001','CI REVISÃO ALICE','CI REVISAO 039',true),
('f9000000-0000-4000-8000-000000000002','CI REVISÃO BRUNO','CI REVISAO 039',true);
INSERT INTO public.exam_supervision(exam_id,class_group,enabled,require_code)
VALUES('f9000000-0000-4000-8000-000000000010','CI REVISAO 039',true,false);
INSERT INTO public.questions(id,exam_id,position,type,stem,options,correct_answer,points,active,explanation)
VALUES
('f9000000-0000-4000-8000-000000000021',
 'f9000000-0000-4000-8000-000000000010',1,'objective',
 'Qual opção corresponde à alternativa correta?',
 '[{"key":"A","text":"Correta"},{"key":"B","text":"Incorreta"},{"key":"C","text":"Outra"},{"key":"D","text":"Outra"}]'::jsonb,'A',0.25,true,'Justificativa da questão 1'),
('f9000000-0000-4000-8000-000000000022',
 'f9000000-0000-4000-8000-000000000010',2,'objective',
 'Questão anulada',
 '[{"key":"A","text":"A"},{"key":"B","text":"B"},{"key":"C","text":"C"},{"key":"D","text":"D"}]'::jsonb,'C',0.25,true,'Justificativa da questão 2');
INSERT INTO public.exam_question_annulments(question_id,exam_id,reason)
VALUES('f9000000-0000-4000-8000-000000000022',
 'f9000000-0000-4000-8000-000000000010','Anulação de teste');
SET LOCAL ROLE anon;
SELECT set_config('ci039.alice_lobby',
 (public.student_lobby_join('ci-revisao-039','CI REVISÃO ALICE')->>'lobby_token'),true);
SELECT set_config('ci039.bruno_lobby',
 (public.student_lobby_join('ci-revisao-039','CI REVISÃO BRUNO')->>'lobby_token'),true);
SET LOCAL ROLE postgres;
INSERT INTO public.attempts(id,exam_id,student_id,session_token,status,started_at)
VALUES
('f9000000-0000-4000-8000-000000000031',
 'f9000000-0000-4000-8000-000000000010',
 'f9000000-0000-4000-8000-000000000001',
 'f9000000-0000-4000-8000-000000000041',
 'in_progress',now()-interval '10 minutes'),
('f9000000-0000-4000-8000-000000000032',
 'f9000000-0000-4000-8000-000000000010',
 'f9000000-0000-4000-8000-000000000002',
 'f9000000-0000-4000-8000-000000000042',
 'in_progress',now()-interval '10 minutes');
INSERT INTO public.answers(attempt_id,question_id,answer)
VALUES('f9000000-0000-4000-8000-000000000031',
 'f9000000-0000-4000-8000-000000000021','{"value":"B"}'::jsonb);
UPDATE public.attempts
SET status='submitted',score=5,max_score=10,submitted_at=now(),submission_reason='submitted'
WHERE id='f9000000-0000-4000-8000-000000000031';
SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb; q jsonb;denied boolean:=false;
BEGIN
 r:=public.student_exam_review('f9000000-0000-4000-8000-000000000041',NULL);
 IF (r->>'review_released')::boolean<>false OR (r->>'score') IS NOT NULL
 THEN RAISE EXCEPTION 'A prova divulgou nota antes da liberação';END IF;
 IF jsonb_array_length(r->'questions')<>2
 THEN RAISE EXCEPTION 'Conferência não trouxe todas as questões';END IF;
 SELECT x INTO q FROM jsonb_array_elements(r->'questions') x
 WHERE (x->>'position')::integer=1;
 IF q->'answer'->>'value'<>'B' OR q->>'correct_answer' IS NOT NULL
 OR q->>'explanation' IS NOT NULL OR (q->>'is_correct') IS NOT NULL
 THEN RAISE EXCEPTION 'Respostas não preservadas ou gabarito vazou';END IF;
 r:=public.student_exam_review(NULL,current_setting('ci039.alice_lobby')::uuid);
 IF r->>'review_released'<>'false' OR jsonb_array_length(r->'questions')<>2
 THEN RAISE EXCEPTION 'Revisão pelo pátio falhou';END IF;
 BEGIN
 PERFORM public.student_exam_review(NULL,current_setting('ci039.bruno_lobby')::uuid);
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Aluno não finalizado conseguiu revisar';END IF;
 denied:=false;
 BEGIN
 PERFORM public.student_exam_review('f9000000-0000-4000-8000-000000000042',NULL);
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Revisão antes de finalizar foi autorizada';END IF;
 denied:=false;
 BEGIN
 PERFORM public.student_exam_review('f9000000-0000-4000-8000-000000000043',NULL);
 EXCEPTION WHEN OTHERS THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Token arbitrário acessou revisão';END IF;
 IF has_function_privilege('anon','public.teacher_exam_review_release(text)','EXECUTE')
 THEN RAISE EXCEPTION 'Aluno pode liberar gabarito';END IF;
 IF has_table_privilege('anon','public.exam_review_release','SELECT')
 THEN RAISE EXCEPTION 'Tabela de liberação exposta';END IF;
END;$test$;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb;
BEGIN
 r:=public.teacher_exam_review_status('ci-revisao-039');
 IF r->>'released'<>'false' OR (r->>'pending')::integer<>1
 OR (r->>'finished')::integer<>1
 THEN RAISE EXCEPTION 'Controle docente não identificou provas abertas';END IF;
 r:=public.teacher_exam_review_release('ci-revisao-039');
 IF r->>'ok'<>'true' OR r->>'released'<>'true' OR (r->>'pending')::integer<>1
 THEN RAISE EXCEPTION 'Liberação docente falhou';END IF;
 r:=public.teacher_exam_review_release('ci-revisao-039');
 IF r->>'already_released'<>'true'
 THEN RAISE EXCEPTION 'Liberação não foi idempotente';END IF;
END;$test$;
SET LOCAL ROLE anon;
DO $test$
DECLARE r jsonb;q1 jsonb;q2 jsonb;
BEGIN
 r:=public.student_exam_review(NULL,current_setting('ci039.alice_lobby')::uuid);
 IF r->>'review_released'<>'true' OR (r->>'score')::numeric<>5
 THEN RAISE EXCEPTION 'Correção não disponível após liberação';END IF;
 SELECT x INTO q1 FROM jsonb_array_elements(r->'questions') x
 WHERE (x->>'position')::integer=1;
 SELECT x INTO q2 FROM jsonb_array_elements(r->'questions') x
 WHERE (x->>'position')::integer=2;
 IF q1->>'correct_answer'<>'A' OR q1->>'explanation'<>'Justificativa da questão 1'
 OR q1->>'is_correct'<>'false'
 THEN RAISE EXCEPTION 'Correção comentada incorreta';END IF;
 IF q2->>'annulled'<>'true' OR q2->>'is_correct'<>'true'
 THEN RAISE EXCEPTION 'Anulação não creditada na revisão';END IF;
 r:=public.student_lobby_return(current_setting('ci039.alice_lobby')::uuid);
 IF r->>'finished'<>'true' THEN RAISE EXCEPTION 'Retorno ao pátio falhou';END IF;
 r:=public.student_exam_review(NULL,current_setting('ci039.alice_lobby')::uuid);
 IF r->>'review_released'<>'true'
 THEN RAISE EXCEPTION 'Não permitiu reabrir revisão no pátio';END IF;
END;$test$;
SET LOCAL ROLE postgres;
DO $test$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.attempts WHERE
  id='f9000000-0000-4000-8000-000000000031' AND status='submitted'
  AND score=5 AND max_score=10)
 OR NOT EXISTS(SELECT 1 FROM public.grade_history WHERE
  attempt_id='f9000000-0000-4000-8000-000000000031' AND score=5)
 OR NOT EXISTS(SELECT 1 FROM public.attempts WHERE
  id='f9000000-0000-4000-8000-000000000032' AND status='in_progress')
 THEN RAISE EXCEPTION 'Revisão alterou tentativas ou histórico';END IF;
END;$test$;
ROLLBACK;

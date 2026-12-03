-- Histórico geral com múltiplas turmas e avaliações; dados fictícios em transação.
BEGIN;
INSERT INTO public.grade_history(
 attempt_id,exam_id,student_id,exam_slug,exam_title,student_name,
 class_group,status,score,max_score,submitted_at,submission_reason)
VALUES
('f6000000-0000-4000-8000-000000000001','f6000000-0000-4000-8000-000000000011',
 'f6000000-0000-4000-8000-000000000021','ci-036-simulado','CI Simulado','CI ALUNO ALFA',
 'CI TURMA A','submitted',8,10,now()-interval '2 hours','submitted'),
('f6000000-0000-4000-8000-000000000002','f6000000-0000-4000-8000-000000000012',
 'f6000000-0000-4000-8000-000000000022','ci-036-prova','CI Prova','CI ALUNO BETA',
 'CI TURMA B','auto_submitted',6,10,now()-interval '1 hour','time_expired'),
('f6000000-0000-4000-8000-000000000003','f6000000-0000-4000-8000-000000000011',
 'f6000000-0000-4000-8000-000000000021','ci-036-simulado','CI Simulado','CI ALUNO ALFA',
 'CI TURMA A','submitted',9,10,now(),'submitted');

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb; all_results jsonb;
BEGIN
 all_results:=public.teacher_grade_history_overview(NULL,NULL,NULL,1,20);
 IF (all_results->>'total')::int<>3 OR jsonb_array_length(all_results->'rows')<>3
 THEN RAISE EXCEPTION 'Histórico geral não retorna três finalizações';END IF;
 IF (all_results->'rows'->0->>'exam_slug')<>'ci-036-simulado'
 THEN RAISE EXCEPTION 'Ordem cronológica incorreta';END IF;
 IF (all_results->'rows'->0 ? 'responses') OR
    (all_results->'rows'->0 ? 'correct_answer')
 THEN RAISE EXCEPTION 'Histórico expôs respostas ou gabaritos';END IF;
 IF jsonb_array_length(all_results->'classes')<>2 OR
    jsonb_array_length(all_results->'exams')<>2
 THEN RAISE EXCEPTION 'Filtros de turma/avaliação incompletos';END IF;
 r:=public.teacher_grade_history_overview(NULL,'CI TURMA A',NULL,1,20);
 IF (r->>'total')::int<>2 THEN RAISE EXCEPTION 'Filtro por turma incorreto';END IF;
 r:=public.teacher_grade_history_overview(NULL,NULL,'ci-036-prova',1,20);
 IF (r->>'total')::int<>1 OR (r->'rows'->0->>'submission_reason')<>'time_expired'
 THEN RAISE EXCEPTION 'Filtro de prova e motivo incorretos';END IF;
 r:=public.teacher_grade_history_overview('alfa',NULL,NULL,1,1);
 IF (r->>'total')::int<>2 OR (r->>'total_pages')::int<>2
 THEN RAISE EXCEPTION 'Busca/paginação incorretas';END IF;
 r:=public.teacher_grade_history_overview('alfa',NULL,NULL,2,1);
 IF jsonb_array_length(r->'rows')<>1
 THEN RAISE EXCEPTION 'Página 2 incorreta';END IF;
 IF has_function_privilege('anon',
   'public.teacher_grade_history_overview(text,text,text,integer,integer)','EXECUTE')
 THEN RAISE EXCEPTION 'Público pode consultar histórico restrito';END IF;
END;$test$;
SET LOCAL ROLE anon;
DO $test$
DECLARE blocked boolean:=false;
BEGIN
 BEGIN PERFORM public.teacher_grade_history_overview(NULL,NULL,NULL,1,20);
 EXCEPTION WHEN OTHERS THEN blocked:=true; END;
 IF NOT blocked THEN RAISE EXCEPTION 'Anônimo consultou histórico do professor';END IF;
END;$test$;
SET LOCAL ROLE postgres;
ROLLBACK;

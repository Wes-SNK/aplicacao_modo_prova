-- Testes 038: expansão sem reiniciar, correção de prazo, imutabilidade e acesso.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE
 old_start timestamptz; r jsonb; blocked boolean;
 new_deadline timestamptz; n integer;
BEGIN
 SELECT (x->>'started_at')::timestamptz INTO old_start
 FROM jsonb_array_elements(public.teacher_dashboard('ci-038-prorrogacao')->'attempts') x
 WHERE x->>'attempt_id'='f8000000-0000-4000-8000-000000000030';
 r:=public.teacher_extend_exam_time('ci-038-prorrogacao',15);
 IF (r->>'duration_minutes')::integer<>75 OR (r->>'added_minutes')::integer<>15
   OR (r->>'in_progress')::integer<>1 OR (r->>'already_finalized')::integer<>1
 THEN RAISE EXCEPTION 'Extensão inicial não retornou os dados corretos: %',r;END IF;
 IF NOT EXISTS(SELECT 1 FROM
   jsonb_array_elements(public.teacher_dashboard('ci-038-prorrogacao')->'attempts') x
   WHERE x->>'attempt_id'='f8000000-0000-4000-8000-000000000030'
     AND (x->>'started_at')::timestamptz IS NOT DISTINCT FROM old_start)
 THEN RAISE EXCEPTION 'Alterou o horário original da tentativa';END IF;
 IF NOT EXISTS(SELECT 1 FROM
   jsonb_array_elements(public.teacher_dashboard('ci-038-prorrogacao')->'attempts') x
   WHERE x->>'attempt_id'='f8000000-0000-4000-8000-000000000031'
     AND (x->>'score')::numeric=8)
 THEN RAISE EXCEPTION 'Nota finalizada mudou durante a extensão';END IF;
 r:=public.student_exam_heartbeat('f8000000-0000-4000-8000-000000000040',1);
 new_deadline:=old_start+interval '75 minutes';
 IF (r->>'duration_minutes')::int<>75 OR
    (r->>'ends_at')::timestamptz IS DISTINCT FROM new_deadline
 THEN RAISE EXCEPTION 'Heartbeat não sincronizou o prazo estendido: %',r;END IF;
 blocked:=false;
 BEGIN
   PERFORM public.submit_attempt('f8000000-0000-4000-8000-000000000040','time_expired');
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Cronômetro antigo encerrou avaliação antes do prazo';END IF;
 IF NOT EXISTS(SELECT 1 FROM
   jsonb_array_elements(public.teacher_dashboard('ci-038-prorrogacao')->'attempts') x
   WHERE x->>'attempt_id'='f8000000-0000-4000-8000-000000000030'
   AND x->>'status'='in_progress')
 THEN RAISE EXCEPTION 'Tentativa foi encerrada antecipadamente';END IF;
 r:=public.teacher_update_exam_settings(
   'ci-038-prorrogacao','CI 038 Prova estendida',90,5,false,'exam');
 IF (r->>'duration_minutes')::int<>90 OR (r->>'max_occurrences')::int<>5
   OR (r->>'is_active')::boolean<>false
 THEN RAISE EXCEPTION 'Alteração não regressiva de parâmetros falhou: %',r;END IF;
 blocked:=false;
 BEGIN
 PERFORM public.teacher_update_exam_settings('ci-038-prorrogacao','CI',80,5,false,'exam');
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Redução do tempo foi permitida';END IF;
 blocked:=false;
 BEGIN
 PERFORM public.teacher_update_exam_settings('ci-038-prorrogacao','CI',90,3,false,'exam');
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Redução de ocorrências foi permitida';END IF;
 blocked:=false;
 BEGIN
 PERFORM public.teacher_update_exam_settings('ci-038-prorrogacao','CI',90,5,false,'simulation');
 EXCEPTION WHEN OTHERS THEN blocked:=true;END;
 IF NOT blocked THEN RAISE EXCEPTION 'Mudança do modo da prova foi permitida';END IF;
 r:=public.teacher_extend_exam_time('ci-038-prorrogacao',10);
 IF (r->>'duration_minutes')::int<>100 THEN RAISE EXCEPTION 'Segundo acréscimo falhou';END IF;
  IF has_table_privilege('anon','public.exam_time_extensions','SELECT') OR
 has_table_privilege('authenticated','public.exam_time_extensions','SELECT')
 THEN RAISE EXCEPTION 'Auditoria sensível exposta à API';END IF;
 IF has_function_privilege('anon','public.teacher_extend_exam_time(text,integer)','EXECUTE')
 THEN RAISE EXCEPTION 'Alunos conseguem prorrogar prova';END IF;
END;$test$;
SET LOCAL ROLE postgres;
DO $check$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM public.exam_time_extensions
 WHERE exam_id='f8000000-0000-4000-8000-000000000010';
 IF n<>3 THEN RAISE EXCEPTION 'Auditoria não registrou três alterações de prazo: %',n;END IF;
 IF NOT EXISTS(
   SELECT 1 FROM public.answers WHERE attempt_id='f8000000-0000-4000-8000-000000000030'
    AND answer='{"value":"A"}'::jsonb)
 THEN RAISE EXCEPTION 'Resposta alterada durante prorrogação';END IF;
END;$check$;
-- Simular prazo realmente vencido: a conclusão continua automática, sem
-- perder o horário de início original ou a correção das respostas.
UPDATE public.attempts SET started_at=now()-interval '110 minutes'
WHERE id='f8000000-0000-4000-8000-000000000030';
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','99999999-9999-4999-8999-999999999999',true);
DO $test$
DECLARE r jsonb;
BEGIN
 r:=public.submit_attempt('f8000000-0000-4000-8000-000000000040','time_expired');
 IF (r->>'status')<>'auto_submitted'
 THEN RAISE EXCEPTION 'Expiração real não finalizou a tentativa';END IF;
 IF NOT EXISTS(SELECT 1 FROM
   jsonb_array_elements(public.teacher_dashboard('ci-038-prorrogacao')->'grade_history') h
 WHERE h->>'attempt_id'='f8000000-0000-4000-8000-000000000030'
 AND h->>'status'='auto_submitted' AND (h->>'score')::numeric=10
 AND (h->>'max_score')::numeric=10)
 THEN RAISE EXCEPTION 'Expiração não preservou nota imutável';END IF;
END;$test$;
SET LOCAL ROLE postgres;
ROLLBACK;

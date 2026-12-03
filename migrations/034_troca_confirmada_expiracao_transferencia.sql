-- 034: troca confirmada, aluno pronto transferível, expiração automática (sem excluir histórico)
CREATE OR REPLACE FUNCTION public.teacher_class_set_exam(p_class_group text, p_exam_slug text, p_confirm_active boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_exam public.exams;v_previous uuid;v_count int;v_assigned text;v_pending int:=0;v_lobby int:=0;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso do professor necessário';END IF;
 IF p_class_group IS NULL OR btrim(p_class_group)=''
 THEN RAISE EXCEPTION 'Selecione uma turma';END IF;
 -- Serializa trocas concorrentes envolvendo a mesma turma.
 PERFORM pg_advisory_xact_lock(hashtext('modo-prova-class:'||p_class_group));
 SELECT count(*) INTO v_count FROM public.students
 WHERE active AND public._student_in_class(id,p_class_group);
 IF v_count=0 THEN RAISE EXCEPTION 'Turma sem estudantes ativos';END IF;
 SELECT * INTO v_exam FROM public.exams WHERE slug=p_exam_slug FOR UPDATE;
 IF v_exam.id IS NULL THEN RAISE EXCEPTION 'Selecione uma avaliação válida';END IF;
 IF EXISTS(SELECT 1 FROM public.exam_presets p
  WHERE p.exam_id=v_exam.id AND p.archived)
 THEN RAISE EXCEPTION 'Não é possível aplicar um preset arquivado';END IF;
 SELECT class_group INTO v_assigned FROM public.class_current_exam
 WHERE exam_id=v_exam.id AND class_group<>p_class_group;
 IF v_assigned IS NOT NULL
 THEN RAISE EXCEPTION 'Esta avaliação já está em uso na turma %',v_assigned;END IF;
 -- Um estudante transferido mantém notas e tentativas antigas. Não interpretar
 -- a turma ATUAL do estudante como turma original da tentativa.
 IF EXISTS(SELECT 1 FROM public.exam_supervision sup
   WHERE sup.exam_id=v_exam.id AND sup.class_group<>p_class_group)
 THEN RAISE EXCEPTION 'A avaliação já pertence a outra turma. Duplique o preset';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.exam_supervision sup
   WHERE sup.exam_id=v_exam.id AND sup.class_group=p_class_group)
 AND EXISTS(SELECT 1 FROM public.attempts a
   JOIN public.students s ON s.id=a.student_id
   WHERE a.exam_id=v_exam.id AND NOT public._student_in_class(s.id,p_class_group))
 THEN RAISE EXCEPTION 'A avaliação já possui tentativas de outra turma. Duplique o preset';END IF;
 SELECT exam_id INTO v_previous FROM public.class_current_exam
 WHERE class_group=p_class_group FOR UPDATE;
 IF v_previous IS DISTINCT FROM v_exam.id AND v_previous IS NOT NULL THEN
   SELECT count(*) INTO v_pending FROM public.attempts a
     WHERE a.exam_id=v_previous AND a.status IN ('ready','in_progress');
   SELECT count(*) INTO v_lobby FROM public.exam_lobby l
     WHERE l.exam_id=v_previous AND l.lobby_allowed
       AND l.last_seen_at>now()-interval '45 seconds';
   IF (v_pending>0 OR v_lobby>0) AND NOT coalesce(p_confirm_active,false)
   THEN RAISE EXCEPTION 'CONFIRMACAO_TROCA_COM_TENTATIVAS: % tentativa(s) pendente(s) e % aluno(s) na sala de espera',v_pending,v_lobby;END IF;
 END IF;
 INSERT INTO public.class_current_exam(class_group,exam_id,updated_by)
 VALUES(p_class_group,v_exam.id,auth.uid())
 ON CONFLICT(class_group) DO UPDATE SET exam_id=EXCLUDED.exam_id,
 updated_by=EXCLUDED.updated_by,updated_at=now();
 -- Nova aplicação exige uma nova liberação individual: nenhuma autorização
 -- antiga atravessa a troca de avaliação.
 IF v_previous IS DISTINCT FROM v_exam.id THEN
   UPDATE public.exam_lobby SET authorized=false
   WHERE exam_id=v_exam.id OR exam_id=v_previous;
 END IF;
 -- Somente a avaliação selecionada pode admitir alunos dessa turma.
 UPDATE public.exam_supervision SET enabled=false,updated_at=now()
 WHERE class_group=p_class_group AND exam_id<>v_exam.id AND enabled=true;
 INSERT INTO public.exam_supervision(exam_id,class_group,enabled,require_code,updated_by)
 VALUES(v_exam.id,p_class_group,true,false,auth.uid())
 ON CONFLICT(exam_id) DO UPDATE SET
  class_group=EXCLUDED.class_group,enabled=true,
  require_code=false,updated_by=EXCLUDED.updated_by,updated_at=now();
 RETURN jsonb_build_object('ok',true,'class_group',p_class_group,
   'exam_slug',v_exam.slug,'exam_title',v_exam.title,'student_count',v_count,
   'pending_attempts',v_pending,'students_in_lobby',v_lobby);
END;$function$;
REVOKE ALL ON FUNCTION public.teacher_class_set_exam(text,text,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_class_set_exam(text,text,boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.teacher_student_save(p_student_id uuid,p_name text,p_class_group text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE v_student public.students;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado';END IF;
 IF length(btrim(coalesce(p_name,''))) NOT BETWEEN 3 AND 120 OR
    length(btrim(coalesce(p_class_group,''))) NOT BETWEEN 1 AND 80
 THEN RAISE EXCEPTION 'Nome ou turma inválidos';END IF;
 IF EXISTS(SELECT 1 FROM public.students s WHERE s.id IS DISTINCT FROM p_student_id
   AND s.active AND s.class_group=btrim(p_class_group)
   AND lower(btrim(s.name))=lower(btrim(p_name)))
 THEN RAISE EXCEPTION 'Estudante já cadastrado nessa turma';END IF;
 IF p_student_id IS NULL THEN
   INSERT INTO public.students(name,class_group,active)
   VALUES(btrim(p_name),btrim(p_class_group),true) RETURNING * INTO v_student;
 ELSE
   -- Tentativa ready é somente preparada, sem início. Permitir transferência.
   IF EXISTS(SELECT 1 FROM public.attempts a WHERE a.student_id=p_student_id
     AND a.status='in_progress') AND EXISTS(SELECT 1 FROM public.students s
     WHERE s.id=p_student_id AND s.class_group IS DISTINCT FROM btrim(p_class_group))
   THEN RAISE EXCEPTION 'Aluno com prova em andamento: aguarde a finalização para mudar a turma';END IF;
   UPDATE public.students SET name=btrim(p_name),class_group=btrim(p_class_group)
     WHERE id=p_student_id RETURNING * INTO v_student;
 END IF;
 IF v_student.id IS NULL THEN RAISE EXCEPTION 'Estudante não encontrado';END IF;
 RETURN jsonb_build_object('ok',true,'id',v_student.id);
END;$fn$;
CREATE OR REPLACE FUNCTION public.teacher_student_save_with_classes(
 p_student_id uuid,p_name text,p_class_group text,
 p_extra_classes text[] DEFAULT '{}'::text[],p_confirm_additional boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE v_id uuid;v_group text;v_extras text[];v_previous text[];v_existing_group text;
        v_result jsonb;v_candidate text;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 v_group:=btrim(coalesce(p_class_group,''));
 IF length(btrim(coalesce(p_name,''))) NOT BETWEEN 3 AND 120 OR
   length(v_group) NOT BETWEEN 1 AND 80
 THEN RAISE EXCEPTION 'Nome ou turma inválidos';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.students WHERE class_group=v_group
   UNION SELECT 1 FROM public.class_current_exam WHERE class_group=v_group)
 THEN RAISE EXCEPTION 'Selecione uma turma existente';END IF;
 IF coalesce(array_length(p_extra_classes,1),0)>20
 THEN RAISE EXCEPTION 'Número de vínculos adicionais excedido';END IF;
 IF EXISTS(SELECT 1 FROM unnest(coalesce(p_extra_classes,'{}'::text[])) x
     WHERE length(btrim(coalesce(x,''))) NOT BETWEEN 1 AND 80)
 THEN RAISE EXCEPTION 'Turma adicional inválida';END IF;
 SELECT coalesce(array_agg(DISTINCT btrim(x) ORDER BY btrim(x)),'{}'::text[])
 INTO v_extras FROM unnest(coalesce(p_extra_classes,'{}'::text[])) x
 WHERE btrim(x)<>v_group;
 FOREACH v_candidate IN ARRAY v_extras LOOP
   IF NOT EXISTS(SELECT 1 FROM public.students WHERE class_group=v_candidate
      UNION SELECT 1 FROM public.class_current_exam WHERE class_group=v_candidate)
   THEN RAISE EXCEPTION 'Turma adicional não cadastrada: %',v_candidate;END IF;
 END LOOP;
 IF p_student_id IS NOT NULL THEN
   SELECT s.class_group INTO v_existing_group FROM public.students s
   WHERE s.id=p_student_id FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Estudante não encontrado';END IF;
 END IF;
 SELECT coalesce(array_agg(m.class_group ORDER BY m.class_group),'{}'::text[])
 INTO v_previous FROM public.student_class_memberships m WHERE m.student_id=p_student_id;
 IF (v_extras IS DISTINCT FROM v_previous) AND
    (cardinality(v_extras)>0 OR cardinality(v_previous)>0) AND
    NOT coalesce(p_confirm_additional,false)
 THEN RAISE EXCEPTION 'Confirme explicitamente a alteração dos vínculos adicionais';END IF;
 -- Rejeita nomes indistinguíveis dentro de qualquer turma vinculada (principal ou excepcional).
 IF EXISTS(SELECT 1 FROM public.students s
   WHERE s.active AND s.id IS DISTINCT FROM p_student_id
   AND lower(btrim(s.name))=lower(btrim(p_name))
   AND EXISTS(SELECT 1 FROM unnest(array_prepend(v_group,v_extras)) g
      WHERE public._student_in_class(s.id,g))
 ) THEN RAISE EXCEPTION 'Já existe aluno com esse nome em uma das turmas selecionadas';END IF;
 -- Não desconectar aluno com tentativa ou presença ainda ativa da avaliação da turma.
 IF p_student_id IS NOT NULL AND EXISTS(
   SELECT 1 FROM public.exam_supervision sup
   LEFT JOIN public.attempts a ON a.exam_id=sup.exam_id AND a.student_id=p_student_id
   LEFT JOIN public.exam_lobby l ON l.exam_id=sup.exam_id AND l.student_id=p_student_id
   WHERE (sup.class_group=v_existing_group OR sup.class_group=ANY(v_previous))
     AND sup.class_group<>v_group AND NOT sup.class_group=ANY(v_extras)
     AND ((a.status='in_progress') OR
       (l.lobby_allowed AND l.last_seen_at>now()-interval '45 seconds'))
 ) THEN RAISE EXCEPTION 'Não é possível remover vínculo durante tentativa ou presença ativa na sala';END IF;
 v_result:=public.teacher_student_save(p_student_id,p_name,v_group);
 v_id:=(v_result->>'id')::uuid;
 DELETE FROM public.student_class_memberships WHERE student_id=v_id
   AND NOT(class_group=ANY(v_extras));
 INSERT INTO public.student_class_memberships(student_id,class_group,created_by)
 SELECT v_id,unnest(v_extras),auth.uid()
 ON CONFLICT(student_id,class_group) DO NOTHING;
 RETURN jsonb_build_object('ok',true,'id',v_id,'class_group',v_group,
  'extra_classes',to_jsonb(v_extras));
END;$fn$;

CREATE OR REPLACE FUNCTION public.submit_attempt(
 p_session_token uuid,p_reason text DEFAULT 'submitted')
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE a public.attempts;e public.exams;v_expired boolean;
BEGIN
 SELECT * INTO a FROM public.attempts WHERE session_token=p_session_token FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Sessão inválida';END IF;
 SELECT * INTO e FROM public.exams WHERE id=a.exam_id;
 IF a.status IN ('submitted','auto_submitted') THEN
   RETURN jsonb_build_object('status',a.status,'submitted_at',a.submitted_at,
     'score',a.score,'max_score',a.max_score,'assessment_mode',e.assessment_mode);
 END IF;
 IF a.status<>'in_progress' THEN RAISE EXCEPTION 'Tentativa ainda não iniciada';END IF;
 v_expired := e.duration_minutes IS NOT NULL AND a.started_at IS NOT NULL
   AND a.started_at + make_interval(mins=>e.duration_minutes)<=now();
 PERFORM public._grade_attempt(a.id);
 UPDATE public.attempts SET
   status=CASE WHEN v_expired OR p_reason IN ('occurrence_limit','time_expired')
      THEN 'auto_submitted' ELSE 'submitted' END,
   submitted_at=CASE WHEN v_expired THEN a.started_at + make_interval(mins=>e.duration_minutes) ELSE now() END,
    submission_reason=CASE WHEN v_expired THEN 'time_expired' ELSE p_reason END,last_seen_at=now()
 WHERE id=a.id RETURNING * INTO a;
 RETURN jsonb_build_object('status',a.status,'submitted_at',a.submitted_at,
   'score',a.score,'max_score',a.max_score,'assessment_mode',e.assessment_mode);
END;$fn$;
CREATE OR REPLACE FUNCTION public._finalize_expired_attempts()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE v_attempt record;v_finalized integer:=0;
BEGIN
 FOR v_attempt IN
   SELECT a.id,a.started_at + make_interval(mins=>e.duration_minutes) AS deadline
   FROM public.attempts a JOIN public.exams e ON e.id=a.exam_id
   WHERE a.status='in_progress' AND a.started_at IS NOT NULL
     AND e.duration_minutes IS NOT NULL
     AND a.started_at + make_interval(mins=>e.duration_minutes)<=now()
   ORDER BY a.started_at LIMIT 1000 FOR UPDATE OF a SKIP LOCKED
 LOOP
   PERFORM public._grade_attempt(v_attempt.id);
   UPDATE public.attempts SET status='auto_submitted',submitted_at=v_attempt.deadline,
     submission_reason='time_expired',last_seen_at=now()
   WHERE id=v_attempt.id AND status='in_progress';
   v_finalized:=v_finalized+1;
 END LOOP;
 RETURN v_finalized;
END;$fn$;
REVOKE ALL ON FUNCTION public._finalize_expired_attempts() FROM PUBLIC,anon,authenticated;


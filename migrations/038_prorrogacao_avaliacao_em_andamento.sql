-- 038: prorrogação auditada de provas em andamento sem reiniciar tentativas.
-- O prazo de cada aluno permanece iniciado em attempts.started_at.
-- O novo vencimento é started_at + exams.duration_minutes (duração total).
-- Não reabre tentativas/grades já concluídas.

CREATE TABLE IF NOT EXISTS public.exam_time_extensions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  exam_id uuid NOT NULL REFERENCES public.exams(id) ON DELETE RESTRICT,
  previous_duration_minutes integer,
  new_duration_minutes integer,
  added_minutes integer,
  source text NOT NULL CHECK (source IN ('quick_extension','settings')),
  changed_by uuid NOT NULL,
  changed_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.exam_time_extensions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.exam_time_extensions FROM PUBLIC,anon,authenticated;

-- Prorrogação rápida por acréscimo de minutos, com auditoria.
CREATE OR REPLACE FUNCTION public.teacher_extend_exam_time(
  p_exam_slug text, p_add_minutes integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE e public.exams;v_previous integer;v_new integer;v_running integer;v_finalized integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 IF p_add_minutes IS NULL OR p_add_minutes NOT BETWEEN 1 AND 180
 THEN RAISE EXCEPTION 'Informe um acréscimo de 1 a 180 minutos';END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 IF e.duration_minutes IS NULL
 THEN RAISE EXCEPTION 'Esta avaliação já está sem limite de tempo';END IF;
 v_previous:=e.duration_minutes;
 v_new:=v_previous+p_add_minutes;
 IF v_new>300 THEN
   RAISE EXCEPTION 'Duração total máxima: 300 minutos. Restam % minuto(s) disponíveis',300-v_previous;
 END IF;
 SELECT count(*) FILTER(WHERE status='in_progress'),
        count(*) FILTER(WHERE status IN ('submitted','auto_submitted'))
 INTO v_running,v_finalized FROM public.attempts WHERE exam_id=e.id;
 UPDATE public.exams SET duration_minutes=v_new WHERE id=e.id;
 INSERT INTO public.exam_time_extensions(
  exam_id,previous_duration_minutes,new_duration_minutes,added_minutes,source,changed_by
 ) VALUES(e.id,v_previous,v_new,p_add_minutes,'quick_extension',auth.uid());
 RETURN jsonb_build_object(
  'ok',true,'exam_slug',e.slug,'previous_duration_minutes',v_previous,
  'duration_minutes',v_new,'added_minutes',p_add_minutes,
  'in_progress',v_running,'already_finalized',v_finalized);
END;$function$;
REVOKE ALL ON FUNCTION public.teacher_extend_exam_time(text,integer)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_extend_exam_time(text,integer) TO authenticated;

-- Configurações em uso: permitir apenas alterações não regressivas.
-- Título e publicação são mutáveis; limites e prazos só podem aumentar.
-- O modo prova/simulado, e a redução de tempo/ocorrências, ficam bloqueados.
CREATE OR REPLACE FUNCTION public.teacher_update_exam_settings(
 p_exam_slug text,p_title text,p_duration_minutes integer,
 p_max_occurrences integer,p_is_active boolean,p_assessment_mode text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE e public.exams;v_has_attempts boolean;v_previous integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado';END IF;
 IF btrim(coalesce(p_title,''))='' THEN RAISE EXCEPTION 'Título obrigatório';END IF;
 IF p_duration_minutes IS NOT NULL AND
   (p_duration_minutes<5 OR p_duration_minutes>300)
 THEN RAISE EXCEPTION 'Duração inválida';END IF;
 IF p_max_occurrences IS NULL OR p_max_occurrences NOT BETWEEN 1 AND 20
 THEN RAISE EXCEPTION 'Limite de ocorrências inválido';END IF;
 IF p_assessment_mode IS NULL OR p_assessment_mode NOT IN ('exam','simulation')
 THEN RAISE EXCEPTION 'Modo inválido';END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug FOR UPDATE;
 IF e.id IS NULL THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT EXISTS(SELECT 1 FROM public.attempts a WHERE a.exam_id=e.id)
 INTO v_has_attempts;
 IF v_has_attempts THEN
   IF e.assessment_mode IS DISTINCT FROM p_assessment_mode
   THEN RAISE EXCEPTION 'O modo prova/simulado não pode mudar com tentativas registradas';END IF;
   IF p_max_occurrences<e.max_occurrences
   THEN RAISE EXCEPTION 'Não é permitido reduzir o limite de ocorrências durante a aplicação';END IF;
   IF (e.duration_minutes IS NULL AND p_duration_minutes IS NOT NULL)
      OR (e.duration_minutes IS NOT NULL AND p_duration_minutes IS NOT NULL
          AND p_duration_minutes<e.duration_minutes)
   THEN RAISE EXCEPTION 'Não é permitido reduzir o prazo durante a aplicação. É possível apenas ampliar o tempo';END IF;
 END IF;
 v_previous:=e.duration_minutes;
 UPDATE public.exams SET
   title=btrim(p_title),
   duration_minutes=p_duration_minutes,
   max_occurrences=p_max_occurrences,
   is_active=p_is_active,
   assessment_mode=p_assessment_mode
 WHERE id=e.id RETURNING * INTO e;
 IF v_has_attempts AND v_previous IS DISTINCT FROM e.duration_minutes THEN
   INSERT INTO public.exam_time_extensions(
     exam_id,previous_duration_minutes,new_duration_minutes,added_minutes,source,changed_by
   ) VALUES(
     e.id,v_previous,e.duration_minutes,
     CASE WHEN e.duration_minutes IS NULL THEN NULL
       ELSE e.duration_minutes-v_previous END,
     'settings',auth.uid());
 END IF;
 RETURN jsonb_build_object(
   'ok',true,'title',e.title,'duration_minutes',e.duration_minutes,
   'max_occurrences',e.max_occurrences,'is_active',e.is_active,
   'assessment_mode',e.assessment_mode,'has_attempts',v_has_attempts);
END;$function$;
REVOKE ALL ON FUNCTION public.teacher_update_exam_settings(text,text,integer,integer,boolean,text)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_update_exam_settings(text,text,integer,integer,boolean,text)
 TO authenticated;

-- O heartbeat confirma o prazo atual sem alterar started_at, mantendo o
-- cronômetro dos alunos sincronizado mesmo após uma prorrogação do professor.
CREATE OR REPLACE FUNCTION public.student_exam_heartbeat(p_session_token uuid,p_position integer)
 RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE a public.attempts;e public.exams;v_total integer;
BEGIN
 SELECT * INTO a FROM public.attempts WHERE session_token=p_session_token;
 IF a.id IS NULL THEN RAISE EXCEPTION 'Sessão inválida';END IF;
 SELECT * INTO e FROM public.exams WHERE id=a.exam_id;
 SELECT count(*) INTO v_total FROM public.questions WHERE exam_id=a.exam_id AND active;
 IF p_position IS NOT NULL AND (p_position<1 OR p_position>v_total)
 THEN RAISE EXCEPTION 'Posição inválida';END IF;
 IF a.status='in_progress' THEN
  UPDATE public.attempts SET last_seen_at=now() WHERE id=a.id;
  UPDATE public.exam_lobby SET last_seen_at=now(),current_position=p_position
   WHERE exam_id=a.exam_id AND student_id=a.student_id;
 END IF;
 RETURN jsonb_build_object(
  'ok',true,'status',a.status,
  'duration_minutes',e.duration_minutes,
  'max_occurrences',e.max_occurrences,
  'ends_at',CASE WHEN a.started_at IS NULL OR e.duration_minutes IS NULL
    THEN NULL ELSE a.started_at+make_interval(mins=>e.duration_minutes) END);
END;$function$;

-- Defesa contra clientes com cronômetro antigo em cache. Uma submissão
-- AUTOMÁTICA de prazo expirado só pode encerrar a tentativa se o prazo
-- atual do servidor efetivamente tiver terminado.
CREATE OR REPLACE FUNCTION public.submit_attempt(
 p_session_token uuid,p_reason text DEFAULT 'submitted'
) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE a public.attempts;e public.exams;v_expired boolean;
BEGIN
 SELECT * INTO a FROM public.attempts WHERE session_token=p_session_token FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Sessão inválida';END IF;
 SELECT * INTO e FROM public.exams WHERE id=a.exam_id FOR SHARE;
 IF a.status IN ('submitted','auto_submitted') THEN
   RETURN jsonb_build_object('status',a.status,'submitted_at',a.submitted_at,
     'score',a.score,'max_score',a.max_score,'assessment_mode',e.assessment_mode);
 END IF;
 IF a.status<>'in_progress' THEN RAISE EXCEPTION 'Tentativa ainda não iniciada';END IF;
 v_expired := e.duration_minutes IS NOT NULL AND a.started_at IS NOT NULL
   AND a.started_at+make_interval(mins=>e.duration_minutes)<=now();
 IF p_reason='time_expired' AND NOT v_expired THEN
   RAISE EXCEPTION 'Prazo atualizado pelo professor. A avaliação continua em andamento';
 END IF;
 PERFORM public._grade_attempt(a.id);
 UPDATE public.attempts SET
   status=CASE WHEN v_expired OR p_reason IN ('occurrence_limit','time_expired')
      THEN 'auto_submitted' ELSE 'submitted' END,
   submitted_at=CASE WHEN v_expired THEN a.started_at+make_interval(mins=>e.duration_minutes)
      ELSE now() END,
   submission_reason=CASE WHEN v_expired THEN 'time_expired' ELSE p_reason END,
   last_seen_at=now()
 WHERE id=a.id RETURNING * INTO a;
 RETURN jsonb_build_object('status',a.status,'submitted_at',a.submitted_at,
   'score',a.score,'max_score',a.max_score,'assessment_mode',e.assessment_mode);
END;$function$;

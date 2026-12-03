-- 033: Expõe o título e identificador originais da avaliação no histórico do professor.
-- Os campos já existem em grade_history e são preservados como snapshot imutável.
-- Não modifica registros, notas, tentativas, gabaritos ou permissões.
CREATE OR REPLACE FUNCTION public.teacher_dashboard(p_exam_slug text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE e public.exams; arr jsonb; hist jsonb; qcount integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado';END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT count(*) INTO qcount FROM public.questions
 WHERE exam_id=e.id AND active=true AND type='objective';
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'attempt_id',a.id,'student_name',s.name,
   'class_group',coalesce((SELECT g.class_group FROM public.exam_supervision g WHERE g.exam_id=a.exam_id),s.class_group),
   'status',a.status,'created_at',a.created_at,'started_at',a.started_at,
   'submitted_at',a.submitted_at,'occurrences',a.occurrences,
   'score',a.score,'max_score',a.max_score,
   'submission_reason',a.submission_reason,'resume_allowed',a.resume_allowed
 ) ORDER BY s.name),'[]'::jsonb) INTO arr
 FROM public.attempts a JOIN public.students s ON s.id=a.student_id
 WHERE a.exam_id=e.id;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'attempt_id',h.attempt_id,'student_name',h.student_name,
   'exam_title',h.exam_title,'exam_slug',h.exam_slug,
   'class_group',h.class_group,'status',h.status,'score',h.score,
   'max_score',h.max_score,'submitted_at',h.submitted_at,
   'submission_reason',h.submission_reason,'archived_at',h.archived_at
 ) ORDER BY h.submitted_at DESC,h.id DESC),'[]'::jsonb) INTO hist
 FROM public.grade_history h WHERE h.exam_id=e.id;
 RETURN jsonb_build_object(
   'exam_title',e.title,'duration_minutes',e.duration_minutes,
   'max_occurrences',e.max_occurrences,'is_active',e.is_active,
   'assessment_mode',e.assessment_mode,'question_count',qcount,
   'attempts',arr,'grade_history',hist);
END;$function$;

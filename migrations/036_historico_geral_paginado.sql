-- 036: histórico geral de notas, paginado no servidor e somente para o professor.
-- Fonte imutável: grade_history; não modifica dados nem respostas dos estudantes.
CREATE OR REPLACE FUNCTION public.teacher_grade_history_overview(
  p_search text DEFAULT NULL,
  p_class_group text DEFAULT NULL,
  p_exam_slug text DEFAULT NULL,
  p_page integer DEFAULT 1,
  p_page_size integer DEFAULT 20
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
 v_search text:=lower(left(btrim(coalesce(p_search,'')),120));
 v_class text:=nullif(btrim(coalesce(p_class_group,'')),'');
 v_exam text:=nullif(btrim(coalesce(p_exam_slug,'')),'');
 v_page integer:=greatest(1,coalesce(p_page,1));
 v_size integer:=greatest(1,least(100,coalesce(p_page_size,20)));
 v_total integer;
 v_rows jsonb;
 v_classes jsonb;
 v_exams jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor'; END IF;
 -- SELECT da base histórica é limitado: não expõe respostas nem gabaritos.
 SELECT count(*)::integer INTO v_total
 FROM public.grade_history h
 WHERE (v_search='' OR position(v_search IN lower(h.student_name))>0)
   AND (v_class IS NULL OR h.class_group=v_class)
   AND (v_exam IS NULL OR h.exam_slug=v_exam);

 SELECT coalesce(jsonb_agg(jsonb_build_object(
     'attempt_id',h.attempt_id,
     'student_name',h.student_name,
     'class_group',h.class_group,
     'exam_slug',h.exam_slug,
     'exam_title',h.exam_title,
     'score',h.score,
     'max_score',h.max_score,
     'status',h.status,
     'submitted_at',h.submitted_at,
     'submission_reason',h.submission_reason
   ) ORDER BY h.submitted_at DESC,h.id DESC),'[]'::jsonb)
 INTO v_rows
 FROM (
   SELECT id,attempt_id,student_name,class_group,exam_slug,exam_title,
          score,max_score,status,submitted_at,submission_reason
   FROM public.grade_history h
   WHERE (v_search='' OR position(v_search IN lower(h.student_name))>0)
     AND (v_class IS NULL OR h.class_group=v_class)
     AND (v_exam IS NULL OR h.exam_slug=v_exam)
   ORDER BY submitted_at DESC,id DESC
   LIMIT v_size OFFSET ((v_page-1)*v_size)
 ) h;

 SELECT coalesce(jsonb_agg(g.class_group ORDER BY g.class_group),'[]'::jsonb)
 INTO v_classes
 FROM (
   SELECT DISTINCT class_group FROM public.grade_history
   WHERE class_group IS NOT NULL AND btrim(class_group)<>''
 ) g;

 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'slug',e.exam_slug,'title',e.exam_title) ORDER BY e.exam_title,e.exam_slug),'[]'::jsonb)
 INTO v_exams
 FROM (
   SELECT DISTINCT ON (exam_slug) exam_slug,exam_title
   FROM public.grade_history
   ORDER BY exam_slug,submitted_at DESC
 ) e;

 RETURN jsonb_build_object(
   'total',v_total,
   'page',v_page,
   'page_size',v_size,
   'total_pages',greatest(1,ceil(v_total::numeric/v_size)::integer),
   'rows',v_rows,
   'classes',v_classes,
   'exams',v_exams
 );
END;
$function$;
REVOKE ALL ON FUNCTION public.teacher_grade_history_overview(text,text,text,integer,integer)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_grade_history_overview(text,text,text,integer,integer)
  TO authenticated;

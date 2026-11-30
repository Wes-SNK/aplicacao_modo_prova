-- 026: diretório público limitado às turmas com sala preparada.
-- Revela apenas o nome da turma; não expõe estudantes ou conteúdo das avaliações.
CREATE FUNCTION public.student_class_directory()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='public' AS $fn$
 SELECT jsonb_build_object('classes',
   coalesce(jsonb_agg(jsonb_build_object('class_group',c.class_group)
       ORDER BY c.class_group),'[]'::jsonb))
 FROM public.class_current_exam c
 JOIN public.exam_supervision s ON s.exam_id=c.exam_id
   AND s.class_group=c.class_group AND s.enabled
 WHERE EXISTS(SELECT 1 FROM public.students st
   WHERE st.class_group=c.class_group AND st.active)
$fn$;
REVOKE ALL ON FUNCTION public.student_class_directory() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.student_class_directory() TO anon,authenticated;

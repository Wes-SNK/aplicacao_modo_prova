-- 025: Turma como unidade de operação.
-- Somente uma avaliação em uso por turma; histórico e tentativas permanecem vinculados à avaliação original.
CREATE TABLE public.class_current_exam (
  class_group text PRIMARY KEY,
  exam_id uuid NOT NULL UNIQUE REFERENCES public.exams(id),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid
);
ALTER TABLE public.class_current_exam ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.class_current_exam FROM PUBLIC,anon,authenticated;

-- Importação inicial, sem tocar em provas/respostas/notas. Prefere simulado ativo
-- para a turma regular e o laboratório exclusivo da turma TESTE.
INSERT INTO public.class_current_exam(class_group,exam_id)
SELECT DISTINCT ON (s.class_group) s.class_group,e.id
FROM public.exam_supervision s JOIN public.exams e ON e.id=s.exam_id
WHERE s.enabled AND s.class_group IS NOT NULL
ORDER BY s.class_group,
  CASE WHEN e.slug='simulado-4bim-1b-2026' THEN 0
       WHEN e.slug LIKE 'preset-%' THEN 1 ELSE 2 END,
  e.created_at DESC
ON CONFLICT (class_group) DO NOTHING;

-- Desativa supervisões antigas duplicadas: mantém tentativas e as configurações
-- históricas do exame, sem permitir ingresso por uma aplicação não selecionada.
UPDATE public.exam_supervision s
SET enabled=false,updated_at=now()
FROM public.class_current_exam c
WHERE s.class_group=c.class_group AND s.exam_id<>c.exam_id AND s.enabled;

CREATE FUNCTION public.teacher_class_overview()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE classes_json jsonb; exams_json jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso do professor necessário';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'class_group',g.class_group,'student_count',g.qty,
  'exam_slug',e.slug,'exam_title',e.title,'exam_is_active',e.is_active,
  'assessment_mode',e.assessment_mode,
  'question_count',(SELECT count(*) FROM public.questions q WHERE q.exam_id=e.id AND q.active),
  'attempt_count',(SELECT count(*) FROM public.attempts a WHERE a.exam_id=e.id),
  'help_count',(SELECT count(*) FROM public.exam_lobby l
     WHERE l.exam_id=e.id AND l.help_requested_at IS NOT NULL
       AND (l.help_resolved_at IS NULL OR l.help_resolved_at<l.help_requested_at))
 ) ORDER BY g.class_group),'[]'::jsonb) INTO classes_json
 FROM (SELECT class_group,count(*)::int qty FROM public.students
   WHERE active AND class_group IS NOT NULL AND btrim(class_group)<>''
   GROUP BY class_group) g
 LEFT JOIN public.class_current_exam c ON c.class_group=g.class_group
 LEFT JOIN public.exams e ON e.id=c.exam_id;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'slug',e.slug,'title',e.title,'is_active',e.is_active,
  'assessment_mode',e.assessment_mode,
  'question_count',(SELECT count(*) FROM public.questions q WHERE q.exam_id=e.id AND q.active),
  'attempt_count',(SELECT count(*) FROM public.attempts a WHERE a.exam_id=e.id)
 ) ORDER BY e.created_at DESC),'[]'::jsonb) INTO exams_json
 FROM public.exams e LEFT JOIN public.exam_presets p ON p.exam_id=e.id
 WHERE coalesce(p.archived,false)=false;
 RETURN jsonb_build_object('classes',classes_json,'exams',exams_json);
END;$fn$;

CREATE FUNCTION public.teacher_class_set_exam(p_class_group text,p_exam_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE v_exam public.exams;v_previous uuid;v_count int;v_assigned text;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso do professor necessário';END IF;
 IF p_class_group IS NULL OR btrim(p_class_group)=''
 THEN RAISE EXCEPTION 'Selecione uma turma';END IF;
 -- Serializa trocas concorrentes envolvendo a mesma turma.
 PERFORM pg_advisory_xact_lock(hashtext('modo-prova-class:'||p_class_group));
 SELECT count(*) INTO v_count FROM public.students
 WHERE class_group=p_class_group AND active;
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
 -- Uma prova que já possui registros de outra turma não pode ser reaproveitada.
 IF EXISTS(SELECT 1 FROM public.attempts a
   JOIN public.students s ON s.id=a.student_id
   WHERE a.exam_id=v_exam.id AND s.class_group<>p_class_group)
 THEN RAISE EXCEPTION 'A avaliação já possui tentativas de outra turma. Duplique o preset';END IF;
 SELECT exam_id INTO v_previous FROM public.class_current_exam
 WHERE class_group=p_class_group FOR UPDATE;
 IF v_previous IS DISTINCT FROM v_exam.id AND v_previous IS NOT NULL THEN
   IF EXISTS(SELECT 1 FROM public.attempts a
     WHERE a.exam_id=v_previous AND a.status IN ('in_progress','ready'))
   THEN RAISE EXCEPTION 'Há tentativas em andamento ou preparadas. Conclua-as antes de trocar a avaliação';END IF;
 END IF;
 INSERT INTO public.class_current_exam(class_group,exam_id,updated_by)
 VALUES(p_class_group,v_exam.id,auth.uid())
 ON CONFLICT(class_group) DO UPDATE SET exam_id=EXCLUDED.exam_id,
 updated_by=EXCLUDED.updated_by,updated_at=now();
 -- Somente a avaliação selecionada pode admitir alunos dessa turma.
 UPDATE public.exam_supervision SET enabled=false,updated_at=now()
 WHERE class_group=p_class_group AND exam_id<>v_exam.id AND enabled=true;
 INSERT INTO public.exam_supervision(exam_id,class_group,enabled,require_code,updated_by)
 VALUES(v_exam.id,p_class_group,true,false,auth.uid())
 ON CONFLICT(exam_id) DO UPDATE SET
  class_group=EXCLUDED.class_group,enabled=true,
  require_code=false,updated_by=EXCLUDED.updated_by,updated_at=now();
 RETURN jsonb_build_object('ok',true,'class_group',p_class_group,
   'exam_slug',v_exam.slug,'exam_title',v_exam.title,'student_count',v_count);
END;$fn$;

-- Endpoint anônimo restrito a resolver a avaliação em uso da turma.
-- Não retorna estudantes, tentativas, notas ou gabaritos.
CREATE FUNCTION public.student_class_entry(p_class_group text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE e public.exams;
BEGIN
 IF p_class_group IS NULL OR length(p_class_group)>80 OR btrim(p_class_group)=''
 THEN RETURN jsonb_build_object('ready',false,'message','Turma inválida');END IF;
 SELECT exams.* INTO e FROM public.class_current_exam c
 JOIN public.exams exams ON exams.id=c.exam_id
 JOIN public.exam_supervision s ON s.exam_id=c.exam_id
 WHERE c.class_group=p_class_group AND s.class_group=c.class_group AND s.enabled;
 IF NOT FOUND THEN
  RETURN jsonb_build_object('ready',false,
   'message','Nenhuma avaliação está preparada para esta turma');
 END IF;
 RETURN jsonb_build_object('ready',true,'exam_slug',e.slug,
   'exam_title',e.title,'is_active',e.is_active);
END;$fn$;

REVOKE ALL ON FUNCTION public.teacher_class_overview(),
  public.teacher_class_set_exam(text,text),public.student_class_entry(text)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_class_overview(),
  public.teacher_class_set_exam(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.student_class_entry(text) TO anon,authenticated;

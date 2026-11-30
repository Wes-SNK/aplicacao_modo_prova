-- 027: bloqueia troca de avaliação com sala ocupada e limpa autorizações de aplicações anteriores.
CREATE OR REPLACE FUNCTION public.teacher_class_set_exam(p_class_group text, p_exam_slug text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
   IF EXISTS(SELECT 1 FROM public.exam_lobby l
     WHERE l.exam_id=v_previous AND l.lobby_allowed
       AND l.last_seen_at>now()-interval '45 seconds')
   THEN RAISE EXCEPTION 'Há estudantes presentes na sala de espera. Aguarde a saída antes de trocar a avaliação';END IF;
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
   'exam_slug',v_exam.slug,'exam_title',v_exam.title,'student_count',v_count);
END;$function$;

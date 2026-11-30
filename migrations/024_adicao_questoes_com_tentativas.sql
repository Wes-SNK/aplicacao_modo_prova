-- 024: liberar inclusão de questões do banco e montagem automática com tentativas.
-- Mantém restrições de autenticação, formato e preset vazio/desativado.
-- Não altera dados existentes nem o histórico de notas.

CREATE OR REPLACE FUNCTION public.teacher_bank_add_to_exam(p_exam_slug text, p_bank_question_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE e public.exams;b public.question_bank;v_position integer;v_id uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado'; END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug FOR UPDATE;
 IF e.id IS NULL THEN RAISE EXCEPTION 'Avaliação não encontrada'; END IF;
 -- Tentativas existentes geram alerta no painel, mas não bloqueiam a operação.
 SELECT * INTO b FROM public.question_bank WHERE id=p_bank_question_id;
 IF b.id IS NULL THEN RAISE EXCEPTION 'Questão não encontrada no banco'; END IF;
 IF NOT public._valid_objective_options(b.options,b.correct_answer)
 THEN RAISE EXCEPTION 'Formato de alternativas inválido'; END IF;
 IF EXISTS(SELECT 1 FROM public.questions WHERE exam_id=e.id AND type='objective'
   AND stem=b.stem AND options=b.options AND correct_answer=b.correct_answer)
 THEN RAISE EXCEPTION 'Esta questão já consta na avaliação'; END IF;
 SELECT coalesce(max(position),0)+1 INTO v_position FROM public.questions WHERE exam_id=e.id;
 INSERT INTO public.questions(exam_id,position,type,stem,options,correct_answer,
                              points,active,explanation,difficulty)
 VALUES(e.id,v_position,'objective',b.stem,b.options,b.correct_answer,b.points,true,
        b.explanation,b.difficulty) RETURNING id INTO v_id;
 RETURN jsonb_build_object('ok',true,'question_id',v_id,'position',v_position);
END;
$function$;

CREATE OR REPLACE FUNCTION public.teacher_preset_autofill(p_exam_slug text, p_plan jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_exam public.exams;v_row record;v_difficulty text;v_needed integer;
 v_available integer;v_inserted integer:=0;v_total integer:=0;
 v_count_subjects integer;v_count_distinct integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso do professor necessário'; END IF;
 SELECT e.* INTO v_exam FROM public.exams e
  JOIN public.exam_presets p ON p.exam_id=e.id
  WHERE e.slug=p_exam_slug AND p.created_by=auth.uid() AND NOT p.archived FOR UPDATE OF e;
 IF v_exam.id IS NULL THEN RAISE EXCEPTION 'Preset próprio não encontrado ou arquivado'; END IF;
 IF v_exam.is_active THEN RAISE EXCEPTION 'Tire o preset do ar antes de montar as questões'; END IF;
 -- Tentativas existentes geram alerta no painel, mas não bloqueiam a operação.
 IF EXISTS(SELECT 1 FROM public.questions q WHERE q.exam_id=v_exam.id) THEN
  RAISE EXCEPTION 'O preenchimento automático exige um preset vazio. Para alterar a seleção, use o banco de questões ou crie um novo preset';
 END IF;
 IF p_plan IS NULL OR jsonb_typeof(p_plan)<>'array' THEN
  RAISE EXCEPTION 'Plano de distribuição inválido';
 END IF;
 SELECT count(*),count(DISTINCT subject)
  INTO v_count_subjects,v_count_distinct
  FROM jsonb_to_recordset(p_plan) AS x(subject text,facil integer,media integer,dificil integer);
 IF v_count_subjects NOT BETWEEN 1 AND 4 OR v_count_subjects<>v_count_distinct THEN
  RAISE EXCEPTION 'Informe de uma a quatro disciplinas, sem repetição';
 END IF;
 FOR v_row IN SELECT * FROM jsonb_to_recordset(p_plan)
   AS x(subject text,facil integer,media integer,dificil integer)
 LOOP
  IF v_row.subject NOT IN ('Lógica de Programação','HTML/CSS','Arquitetura e Manutenção',
                           'Planejamento de Carreira e IA') OR v_row.subject IS NULL THEN
   RAISE EXCEPTION 'Disciplina inválida no plano';
  END IF;
  IF v_row.facil IS NULL OR v_row.media IS NULL OR v_row.dificil IS NULL
     OR v_row.facil NOT BETWEEN 0 AND 50 OR v_row.media NOT BETWEEN 0 AND 50
     OR v_row.dificil NOT BETWEEN 0 AND 50 THEN
   RAISE EXCEPTION 'Quantidades por dificuldade inválidas';
  END IF;
  v_total:=v_total+v_row.facil+v_row.media+v_row.dificil;
  IF v_total>80 THEN RAISE EXCEPTION 'O limite é de 80 questões por preset'; END IF;
  FOR v_difficulty,v_needed IN
   SELECT 'facil',v_row.facil UNION ALL
   SELECT 'media',v_row.media UNION ALL
   SELECT 'dificil',v_row.dificil
  LOOP
   CONTINUE WHEN v_needed=0;
   SELECT count(*) INTO v_available FROM public.question_bank b
    WHERE b.subject=v_row.subject AND b.difficulty=v_difficulty
      AND public._valid_objective_options(b.options,b.correct_answer);
   IF v_available<v_needed THEN
    RAISE EXCEPTION 'Banco insuficiente em % / %: pediu %, disponíveis %',
     v_row.subject,v_difficulty,v_needed,v_available;
   END IF;
   INSERT INTO public.questions(exam_id,position,type,stem,options,correct_answer,
             points,active,explanation,difficulty)
   SELECT v_exam.id,v_inserted+row_number() over(order by candidate.id),
          'objective',candidate.stem,candidate.options,candidate.correct_answer,
          candidate.points,true,candidate.explanation,candidate.difficulty
   FROM (
    SELECT b.* FROM public.question_bank b
    WHERE b.subject=v_row.subject AND b.difficulty=v_difficulty
      AND public._valid_objective_options(b.options,b.correct_answer)
    ORDER BY md5(v_exam.id::text||b.id::text)
    LIMIT v_needed
   ) candidate;
   v_inserted:=v_inserted+v_needed;
  END LOOP;
 END LOOP;
 IF v_inserted<>v_total OR v_total<1 THEN
  RAISE EXCEPTION 'Plano vazio ou incompleto';
 END IF;
 RETURN jsonb_build_object('ok',true,'slug',v_exam.slug,'question_count',v_inserted);
END;
$function$;

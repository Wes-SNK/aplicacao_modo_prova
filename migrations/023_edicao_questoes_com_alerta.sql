-- Migração 023: somente remove a restrição de tentativas nas operações de manutenção de questões.
-- Não altera provas, respostas, tentativas ou histórico de notas; mantém autenticação e validações.

CREATE OR REPLACE FUNCTION public.teacher_delete_question(p_question_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  q public.questions;
begin
  if auth.uid() is null then raise exception 'Acesso negado'; end if;

  select * into q
  from public.questions
  where id=p_question_id
    and type='objective';

  if q.id is null then raise exception 'Questão não encontrada'; end if;
  -- Tentativas existentes geram alerta visual ao professor, sem bloquear manutenção.

  delete from public.questions where id=q.id;

  with ordered as (
    select id,row_number() over(order by position)::integer as new_position
    from public.questions
    where exam_id=q.exam_id
      and type='objective'
  )
  update public.questions p
     set position=-(1000000+o.new_position)
  from ordered o
  where p.id=o.id;

  update public.questions
     set position=abs(position)-1000000
   where exam_id=q.exam_id
     and type='objective'
     and position<0;

  return jsonb_build_object('ok',true);
end;
$function$;

CREATE OR REPLACE FUNCTION public.teacher_move_question(p_question_id uuid, p_direction integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  q public.questions;
  other_q public.questions;
  temp_position integer;
begin
  if auth.uid() is null then raise exception 'Acesso negado'; end if;
  if p_direction not in (-1,1) then raise exception 'Direção inválida'; end if;

  select * into q
  from public.questions
  where id=p_question_id
    and type='objective';

  if q.id is null then raise exception 'Questão não encontrada'; end if;
  -- Tentativas existentes geram alerta visual ao professor, sem bloquear manutenção.

  if p_direction=-1 then
    select * into other_q
    from public.questions
    where exam_id=q.exam_id
      and type='objective'
      and position<q.position
    order by position desc
    limit 1;
  else
    select * into other_q
    from public.questions
    where exam_id=q.exam_id
      and type='objective'
      and position>q.position
    order by position asc
    limit 1;
  end if;

  if other_q.id is null then
    return jsonb_build_object('ok',true);
  end if;

  temp_position := -1000000-q.position;
  update public.questions set position=temp_position where id=q.id;
  update public.questions set position=q.position where id=other_q.id;
  update public.questions set position=other_q.position where id=q.id;

  return jsonb_build_object('ok',true);
end;
$function$;

CREATE OR REPLACE FUNCTION public.teacher_save_question_v3(p_exam_slug text, p_question_id uuid, p_type text, p_stem text, p_options jsonb, p_correct_answer text, p_points numeric, p_active boolean, p_explanation text, p_difficulty text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE e public.exams;q public.questions;v_position integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado'; END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug FOR UPDATE;
 IF e.id IS NULL THEN RAISE EXCEPTION 'Avaliação não encontrada'; END IF;
  -- Tentativas existentes geram alerta visual ao professor, sem bloquear manutenção.
 IF p_type IS DISTINCT FROM 'objective' THEN RAISE EXCEPTION 'Apenas questões objetivas'; END IF;
 IF char_length(btrim(coalesce(p_stem,'')))<10 THEN RAISE EXCEPTION 'Enunciado obrigatório'; END IF;
 IF NOT public._valid_objective_options(p_options,p_correct_answer) THEN
   RAISE EXCEPTION 'Alternativas inválidas: use A–D ou A–E com gabarito correspondente'; END IF;
 IF p_points IS NULL OR p_points<=0 OR p_points>100 THEN RAISE EXCEPTION 'Pontuação inválida'; END IF;
 IF p_difficulty IS NOT NULL AND p_difficulty NOT IN ('facil','media','dificil')
 THEN RAISE EXCEPTION 'Dificuldade inválida'; END IF;
 IF p_question_id IS NULL THEN
   SELECT coalesce(max(position),0)+1 INTO v_position FROM public.questions WHERE exam_id=e.id;
   INSERT INTO public.questions(exam_id,position,type,stem,options,correct_answer,
                                points,active,explanation,difficulty)
   VALUES(e.id,v_position,'objective',btrim(p_stem),p_options,p_correct_answer,
           p_points,coalesce(p_active,true),
           nullif(btrim(coalesce(p_explanation,'')),''),p_difficulty)
   RETURNING * INTO q;
 ELSE
   UPDATE public.questions SET stem=btrim(p_stem),options=p_options,
      correct_answer=p_correct_answer,points=p_points,active=coalesce(p_active,true),
      explanation=nullif(btrim(coalesce(p_explanation,'')),''),difficulty=p_difficulty
   WHERE id=p_question_id AND exam_id=e.id AND type='objective'
   RETURNING * INTO q;
   IF q.id IS NULL THEN RAISE EXCEPTION 'Questão não encontrada'; END IF;
 END IF;
 RETURN jsonb_build_object('ok',true,'question_id',q.id);
END;
$function$;

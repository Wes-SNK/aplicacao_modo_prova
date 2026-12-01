-- 031: novas notas de 0 a 10; histórico finalizado permanece intocado.
CREATE OR REPLACE FUNCTION public._grade_attempt(p_attempt_id uuid)
 RETURNS TABLE(score numeric, max_score numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE a public.attempts; v_score numeric; v_max numeric;
BEGIN
 SELECT * INTO a FROM public.attempts WHERE id=p_attempt_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Tentativa não encontrada';END IF;
 IF a.status IN ('submitted','auto_submitted') THEN
   RAISE EXCEPTION 'Nota finalizada não pode ser recalculada';
 END IF;
 SELECT coalesce(sum(CASE WHEN q.type='objective' AND ans.answer->>'value'=q.correct_answer
    THEN q.points ELSE 0 END),0),
   coalesce(sum(CASE WHEN q.type='objective' THEN q.points ELSE 0 END),0)
 INTO v_score,v_max FROM public.questions q
 LEFT JOIN public.answers ans ON ans.question_id=q.id AND ans.attempt_id=a.id
 WHERE q.exam_id=a.exam_id AND q.active;
 -- Pontuação oficial por avaliação: cada acerto tem peso proporcional,
 -- independente de a prova ter 20 ou 40 questões. Não recalcula notas já finalizadas.
 IF v_max>0 THEN
   v_score:=round(v_score/v_max*10,2);
 ELSE
   v_score:=0;
 END IF;
 v_max:=10;
 UPDATE public.attempts SET score=v_score,max_score=v_max WHERE id=a.id;
 RETURN QUERY SELECT v_score,v_max;
END;$function$;

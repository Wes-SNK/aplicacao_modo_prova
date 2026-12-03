-- 040: apresentar automaticamente a NOTA após a finalização da prova.
-- Sem modificar notas, respostas ou tentativas existentes.
-- Os dados da nota são acessíveis somente mediante token exclusivo do aluno
-- e tentativa já finalizada. O gabarito e a justificativa permanecem
-- restritos até a liberação docente (migração 039).
-- Reaplica a RPC completa de revisão para preservar as verificações de acesso.

CREATE OR REPLACE FUNCTION public.student_exam_review(
 p_session_token uuid DEFAULT NULL,
 p_lobby_token uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $fn$
DECLARE a public.attempts;e public.exams;l public.exam_lobby;
 v_released boolean;v_questions jsonb;v_percentage numeric;
BEGIN
 IF (p_session_token IS NULL)=(p_lobby_token IS NULL) THEN
   RAISE EXCEPTION 'Informe somente um token válido de sessão ou sala de espera';END IF;
 IF p_session_token IS NOT NULL THEN
   SELECT * INTO a FROM public.attempts WHERE session_token=p_session_token;
 ELSE
   SELECT * INTO l FROM public.exam_lobby WHERE lobby_token=p_lobby_token;
   IF NOT FOUND THEN RAISE EXCEPTION 'Sessão da sala inválida';END IF;
   SELECT * INTO a FROM public.attempts
   WHERE exam_id=l.exam_id AND student_id=l.student_id
   ORDER BY created_at DESC LIMIT 1;
 END IF;
 IF a.id IS NULL THEN RAISE EXCEPTION 'Tentativa não encontrada';END IF;
 IF a.status NOT IN ('submitted','auto_submitted') THEN
   RAISE EXCEPTION 'A revisão só fica disponível após a finalização';END IF;
 SELECT * INTO e FROM public.exams WHERE id=a.exam_id;
 SELECT coalesce(released,false) INTO v_released
 FROM public.exam_review_release WHERE exam_id=e.id;
 -- O simulado permanece com correção automática após a finalização.
 v_released:=e.assessment_mode='simulation' OR coalesce(v_released,false);
 SELECT coalesce(jsonb_agg(jsonb_build_object(
     'position',q.position,'stem',q.stem,'options',q.options,
     'answer',coalesce(ans.answer,'{}'::jsonb),
     'annulled',ann.question_id IS NOT NULL,
     'correct_answer',CASE WHEN v_released THEN q.correct_answer ELSE NULL END,
     'is_correct',CASE WHEN v_released THEN
       (ann.question_id IS NOT NULL OR ans.answer->>'value'=q.correct_answer)
       ELSE NULL END,
     'points',q.points,
     'explanation',CASE WHEN v_released THEN q.explanation ELSE NULL END
   ) ORDER BY md5(a.session_token::text||q.id::text)),'[]'::jsonb)
 INTO v_questions
 FROM public.questions q
 LEFT JOIN public.answers ans ON ans.question_id=q.id AND ans.attempt_id=a.id
 LEFT JOIN public.exam_question_annulments ann ON ann.question_id=q.id AND ann.exam_id=q.exam_id
 WHERE q.exam_id=a.exam_id AND q.active AND q.type='objective';
 -- A nota individual é divulgada automaticamente somente após a finalização.
 -- O gabarito e a justificativa continuam protegidos pelo professor.
 v_percentage:=CASE WHEN coalesce(a.max_score,0)>0
    THEN round(a.score/a.max_score*100,1) ELSE 0 END;
 RETURN jsonb_build_object(
    'review_released',v_released,
    'assessment_mode',e.assessment_mode,
    'exam_title',e.title,
    'status',a.status,
    'score',a.score,
    'max_score',a.max_score,
    'percentage',v_percentage,
    'questions',v_questions);
END;$fn$;
REVOKE ALL ON FUNCTION public.student_exam_review(uuid,uuid)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.student_exam_review(uuid,uuid) TO anon,authenticated;


-- 042: gabarito e correção comentada livres APÓS a finalização.
-- Remove a dependência de liberação manual pelo professor para provas e
-- simulados, mantendo a exigência de token privado e tentativa encerrada.
-- Não edita alternativas, respostas, tentativas, notas, históricos nem
-- dados da sala de espera. A tabela antiga de liberação fica inerte para
-- fins de compatibilidade e não interfere na regra nova.
-- Gabarito NÃO é disponibilizado para tentativa 'ready'/'in_progress'.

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
 -- Política pedagógica atual: correção comentada automaticamente liberada
 -- SOMENTE depois de a tentativa estar finalizada. Não depende do painel.
 v_released:=true;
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
 -- O gabarito e a justificativa são liberados após finalizar.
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


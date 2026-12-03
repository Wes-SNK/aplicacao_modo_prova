-- 039: revisão de respostas após finalizar prova, sem divulgar gabarito
-- enquanto o professor não autorizar sua publicação.
-- Sessões já finalizadas voltam a consultar somente suas próprias respostas
-- pelo token do aluno ou pelo token persistido da sala de espera.
-- Nenhuma tentativa, resposta ou nota imutável é alterada.

CREATE TABLE IF NOT EXISTS public.exam_review_release (
  exam_id uuid PRIMARY KEY REFERENCES public.exams(id) ON DELETE RESTRICT,
  released boolean NOT NULL DEFAULT false,
  released_at timestamptz,
  released_by uuid
);
ALTER TABLE public.exam_review_release ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.exam_review_release FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.teacher_exam_review_status(p_exam_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $fn$
DECLARE e public.exams;v_released boolean;v_pending integer;v_finished integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT coalesce(r.released,false) INTO v_released
 FROM public.exam_review_release r WHERE r.exam_id=e.id;
 SELECT count(*) FILTER(WHERE status IN ('ready','in_progress')),
   count(*) FILTER(WHERE status IN ('submitted','auto_submitted'))
 INTO v_pending,v_finished FROM public.attempts WHERE exam_id=e.id;
 RETURN jsonb_build_object('released',coalesce(v_released,false),
   'exam_slug',e.slug,'assessment_mode',e.assessment_mode,
   'pending',v_pending,'finished',v_finished);
END;$fn$;
REVOKE ALL ON FUNCTION public.teacher_exam_review_status(text)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_exam_review_status(text) TO authenticated;

-- A liberação é irreversível durante a aplicação: alunos podem já ter visto
-- o gabarito. O professor confirma expressamente na interface.
CREATE OR REPLACE FUNCTION public.teacher_exam_review_release(p_exam_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $fn$
DECLARE e public.exams;v_pending integer;v_finished integer;v_already boolean;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 IF e.assessment_mode<>'exam' THEN
   RAISE EXCEPTION 'O simulado já apresenta a correção ao finalizar';END IF;
 SELECT count(*) FILTER(WHERE status IN ('ready','in_progress')),
    count(*) FILTER(WHERE status IN ('submitted','auto_submitted'))
 INTO v_pending,v_finished FROM public.attempts WHERE exam_id=e.id;
 IF v_finished=0 THEN RAISE EXCEPTION 'Ainda não há provas finalizadas';END IF;
 SELECT coalesce(released,false) INTO v_already
 FROM public.exam_review_release WHERE exam_id=e.id;
 IF NOT coalesce(v_already,false) THEN
   INSERT INTO public.exam_review_release(exam_id,released,released_at,released_by)
   VALUES(e.id,true,now(),auth.uid())
   ON CONFLICT(exam_id) DO UPDATE SET released=true,
     released_at=now(),released_by=auth.uid();
 END IF;
 RETURN jsonb_build_object('ok',true,'released',true,
   'already_released',coalesce(v_already,false),
   'pending',v_pending,'finished',v_finished);
END;$fn$;
REVOKE ALL ON FUNCTION public.teacher_exam_review_release(text)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_exam_review_release(text) TO authenticated;

-- É intencional que alunos anônimos com um token de sessão privado possam
-- recuperar apenas SUA tentativa finalizada, como as demais APIs dos alunos.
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
 IF v_released THEN
   v_percentage:=CASE WHEN coalesce(a.max_score,0)>0
      THEN round(a.score/a.max_score*100,1) ELSE 0 END;
 END IF;
 RETURN jsonb_build_object(
    'review_released',v_released,
    'assessment_mode',e.assessment_mode,
    'exam_title',e.title,
    'status',a.status,
    'score',CASE WHEN v_released THEN a.score ELSE NULL END,
    'max_score',CASE WHEN v_released THEN a.max_score ELSE NULL END,
    'percentage',v_percentage,
    'questions',v_questions);
END;$fn$;
REVOKE ALL ON FUNCTION public.student_exam_review(uuid,uuid)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.student_exam_review(uuid,uuid) TO anon,authenticated;

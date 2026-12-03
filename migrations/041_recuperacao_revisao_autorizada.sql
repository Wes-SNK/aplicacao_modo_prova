-- 041: recuperação segura de revisão de prova já concluída.
-- Fluxo: nome cadastrado -> solicitação com token aleatório -> professor
-- verifica a identidade presencialmente -> aprovação -> consulta limitada.
-- Não modifica nenhuma tentativa, resposta, nota ou histórico.

CREATE TABLE IF NOT EXISTS public.exam_review_recovery_requests (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 exam_id uuid NOT NULL REFERENCES public.exams(id) ON DELETE RESTRICT,
 student_id uuid NOT NULL REFERENCES public.students(id) ON DELETE RESTRICT,
 request_token uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 status text NOT NULL DEFAULT 'pending'
   CHECK (status IN ('pending','approved','denied')),
 requested_at timestamptz NOT NULL DEFAULT now(),
 expires_at timestamptz NOT NULL DEFAULT (now()+interval '45 minutes'),
 decided_at timestamptz,
 decided_by uuid
);
CREATE INDEX IF NOT EXISTS exam_review_recovery_exam_status_idx
 ON public.exam_review_recovery_requests (exam_id,status,requested_at DESC);
CREATE INDEX IF NOT EXISTS exam_review_recovery_student_idx
 ON public.exam_review_recovery_requests (exam_id,student_id,requested_at DESC);
ALTER TABLE public.exam_review_recovery_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.exam_review_recovery_requests FROM PUBLIC,anon,authenticated;

-- Solicitar não devolve nome, nota, token da tentativa, token do pátio ou
-- qualquer dado sensível. O professor ainda precisa confirmar a identidade.
CREATE OR REPLACE FUNCTION public.student_review_recovery_request(
 p_exam_slug text,p_student_name text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE v_exam public.exams;v_super public.exam_supervision;
 v_student_id uuid;v_matches integer;v_count integer;
 v_request public.exam_review_recovery_requests;
BEGIN
 IF char_length(btrim(coalesce(p_student_name,'')))<3
    OR char_length(p_student_name)>120 THEN
   RAISE EXCEPTION 'Informe seu nome completo cadastrado';END IF;
 SELECT * INTO v_exam FROM public.exams WHERE slug=p_exam_slug;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT * INTO v_super FROM public.exam_supervision WHERE exam_id=v_exam.id AND enabled;
 IF NOT FOUND THEN RAISE EXCEPTION 'Recuperação indisponível nesta avaliação';END IF;
 SELECT count(*) INTO v_matches
 FROM public.students s WHERE s.active AND
   public._student_in_class(s.id,v_super.class_group)
   AND lower(btrim(s.name))=lower(btrim(p_student_name));
 IF v_matches<>1 THEN
   RAISE EXCEPTION 'Não foi possível identificar um estudante único nesta turma';END IF;
 SELECT s.id INTO v_student_id FROM public.students s WHERE s.active AND
   public._student_in_class(s.id,v_super.class_group)
   AND lower(btrim(s.name))=lower(btrim(p_student_name)) LIMIT 1;
 IF NOT EXISTS(SELECT 1 FROM public.attempts a
    WHERE a.exam_id=v_exam.id AND a.student_id=v_student_id
    AND a.status IN ('submitted','auto_submitted')) THEN
   RAISE EXCEPTION 'A recuperação está disponível somente após finalizar a prova';
 END IF;
 SELECT count(*) INTO v_count
 FROM public.exam_review_recovery_requests r
 WHERE r.exam_id=v_exam.id AND r.student_id=v_student_id
 AND r.requested_at>now()-interval '30 minutes';
 IF v_count>=4 THEN RAISE EXCEPTION
   'Limite de solicitações atingido. Peça ajuda ao professor';END IF;
 INSERT INTO public.exam_review_recovery_requests(exam_id,student_id)
 VALUES(v_exam.id,v_student_id) RETURNING * INTO v_request;
 RETURN jsonb_build_object('ok',true,'status','pending',
   'request_token',v_request.request_token,'expires_at',v_request.expires_at);
END;$fn$;
REVOKE ALL ON FUNCTION public.student_review_recovery_request(text,text)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.student_review_recovery_request(text,text) TO anon,authenticated;

-- Consulta por token privado só informa o andamento da solicitação.
-- Não divulga nome, aluno, respostas ou nota antes de aprovação.
CREATE OR REPLACE FUNCTION public.student_review_recovery_status(p_request_token uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE r public.exam_review_recovery_requests;
BEGIN
 SELECT * INTO r FROM public.exam_review_recovery_requests
 WHERE request_token=p_request_token;
 IF NOT FOUND THEN RAISE EXCEPTION 'Solicitação inválida';END IF;
 IF r.expires_at<=now() THEN
   RETURN jsonb_build_object('status','expired');
 END IF;
 RETURN jsonb_build_object('status',r.status);
END;$fn$;
REVOKE ALL ON FUNCTION public.student_review_recovery_status(uuid)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.student_review_recovery_status(uuid) TO anon,authenticated;

-- Solicitações pendentes de uma única avaliação, somente ao professor.
CREATE OR REPLACE FUNCTION public.teacher_review_recovery_list(p_exam_slug text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE v_exam_id uuid;v_items jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 SELECT id INTO v_exam_id FROM public.exams WHERE slug=p_exam_slug;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',r.id,'student_name',s.name,
  'requested_at',r.requested_at,'expires_at',r.expires_at,
  'status',r.status
 ) ORDER BY r.requested_at DESC),'[]'::jsonb)
 INTO v_items
 FROM public.exam_review_recovery_requests r
 JOIN public.students s ON s.id=r.student_id
 WHERE r.exam_id=v_exam_id AND r.status='pending' AND r.expires_at>now();
 RETURN jsonb_build_object('requests',v_items,'count',jsonb_array_length(v_items));
END;$fn$;
REVOKE ALL ON FUNCTION public.teacher_review_recovery_list(text)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_review_recovery_list(text) TO authenticated;

-- O professor confirma a identidade fora do sistema antes de aprovar.
-- A aprovação não cria ou reinicia tentativas, e é irrelevante a uma nota.
CREATE OR REPLACE FUNCTION public.teacher_review_recovery_decide(
 p_request_id uuid,p_approve boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE r public.exam_review_recovery_requests;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor';END IF;
 IF p_approve IS NULL THEN RAISE EXCEPTION 'Decisão inválida';END IF;
 SELECT * INTO r FROM public.exam_review_recovery_requests
 WHERE id=p_request_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Solicitação não encontrada';END IF;
 IF r.status<>'pending' OR r.expires_at<=now() THEN
   RAISE EXCEPTION 'Esta solicitação não está mais pendente';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.attempts a WHERE
   a.exam_id=r.exam_id AND a.student_id=r.student_id
   AND a.status IN ('submitted','auto_submitted')) THEN
   RAISE EXCEPTION 'Não existe prova concluída';END IF;
 UPDATE public.exam_review_recovery_requests
 SET status=CASE WHEN p_approve THEN 'approved' ELSE 'denied' END,
     decided_at=now(),decided_by=auth.uid()
 WHERE id=r.id;
 RETURN jsonb_build_object('ok',true,
   'status',CASE WHEN p_approve THEN 'approved' ELSE 'denied' END);
END;$fn$;
REVOKE ALL ON FUNCTION public.teacher_review_recovery_decide(uuid,boolean)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_review_recovery_decide(uuid,boolean)
 TO authenticated;

-- O aluno usa somente o token autorizado, não recebe o token original
-- da tentativa. A revisão existente aplica a regra de não divulgar gabarito
-- antes da liberação docente. A sessão de recuperação expira em 45 minutos.
CREATE OR REPLACE FUNCTION public.student_review_recovery_access(p_request_token uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE r public.exam_review_recovery_requests;v_session_token uuid;
BEGIN
 SELECT * INTO r FROM public.exam_review_recovery_requests
 WHERE request_token=p_request_token;
 IF NOT FOUND OR r.status<>'approved' OR r.decided_by IS NULL
   OR r.decided_at IS NULL OR r.expires_at<=now() THEN
   RAISE EXCEPTION 'Acesso à revisão não autorizado ou expirado';END IF;
 SELECT a.session_token INTO v_session_token FROM public.attempts a
 WHERE a.exam_id=r.exam_id AND a.student_id=r.student_id
 AND a.status IN ('submitted','auto_submitted')
 ORDER BY a.submitted_at DESC NULLS LAST LIMIT 1;
 IF v_session_token IS NULL THEN
   RAISE EXCEPTION 'Tentativa finalizada não encontrada';END IF;
 -- Não retorna v_session_token; o aluno recebe apenas sua revisão.
 RETURN public.student_exam_review(v_session_token,NULL);
END;$fn$;
REVOKE ALL ON FUNCTION public.student_review_recovery_access(uuid)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.student_review_recovery_access(uuid) TO anon,authenticated;
